import XCTest

/// The Mac App Store set: the app launched on each `ScreenshotCase`, captured once the text only
/// the finished screen shows is there.
final class ScreenshotUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCaptureDiff() throws {
        try capture("01-diff", readyWhen: ["ExpiryScheduler.swift", "components.hour = 9"])
    }

    @MainActor
    func testCapturePullRequest() throws {
        try capture("02-pull-request", readyWhen: ["Remind two days before food expires", "Early shifts are out of the door"])
    }

    @MainActor
    func testCaptureStaging() throws {
        try capture("03-staging", readyWhen: ["ExpiryScheduler.swift", "components.hour = 9"])
    }

    @MainActor
    func testCaptureChooser() throws {
        try capture("04-chooser", readyWhen: ["Warn when a staple runs low", "Remind two days before food expires"])
    }

    @MainActor
    func testCapturePullRequestInfo() throws {
        try capture("05-pull-request-info", readyWhen: ["Remind two days before food expires", "Reminders go out two days ahead"])
    }

    @MainActor
    private func capture(_ name: String, readyWhen texts: [String]) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotCase", name]
        app.launch()
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 60), "the app opened no window")
        for text in texts where !app.waitForVisibleText(text) {
            add(XCTAttachment(string: app.debugDescription))
            XCTFail("\(name) never showed \"\(text)\"")
            return
        }
        // Last: every wait hands focus back to the runner, and an inactive window greys its title bar.
        app.activate()
        let screenshot = window.screenshot()
        add(XCTAttachment(screenshot: screenshot))
        try ScreenshotOutput.write(screenshot, named: name)
    }
}
