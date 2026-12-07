//
//  NokoriUITests.swift
//  NokoriUITests
//
//  Created by Thomas O'Brien on 4/11/26.
//

import XCTest

final class NokoriUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCanMoveBetweenCaptureAndRoll() throws {
        let app = makeApp()
        app.launch()

        let openRoll = app.buttons["capture.openRoll"]
        XCTAssertTrue(openRoll.waitForExistence(timeout: 5))
        openRoll.tap()

        let openCapture = app.buttons["roll.openCapture"]
        XCTAssertTrue(openCapture.waitForExistence(timeout: 3))
        openCapture.tap()

        XCTAssertTrue(openRoll.waitForExistence(timeout: 3))
    }

    @MainActor
    func testCaptureControlsAreDiscoverable() throws {
        let app = makeApp()
        app.launch()

        XCTAssertTrue(app.buttons["capture.overlay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["capture.shutter"].exists)
        XCTAssertTrue(app.buttons["capture.zoom"].exists)
    }

    @MainActor
    func testGuideCanBeDisabledAndRestored() {
        let app = makeApp()
        app.launchArguments.append("-seed-frames")
        app.launch()
        let eye = app.buttons["capture.toggleGuide"]
        XCTAssertTrue(eye.waitForExistence(timeout: 5))
        eye.tap()
        XCTAssertFalse(app.sliders["Guide opacity"].isEnabled)
        eye.tap()
        XCTAssertTrue(app.sliders["Guide opacity"].isEnabled)
        app.buttons["capture.overlay"].tap()
        let off = app.buttons["guide.off"]
        XCTAssertTrue(off.waitForExistence(timeout: 3))
        recordScreen(app, "Guide picker")
        off.tap()
        XCTAssertTrue(eye.waitForNonExistence(timeout: 3))
        app.buttons["capture.overlay"].tap()
        let latest = app.buttons["guide.latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 3))
        latest.tap()
        XCTAssertTrue(eye.waitForExistence(timeout: 3))
    }

    @MainActor
    func testReelRequiresTwoFramesAndRetainsSelectionAfterBack() {
        let app = makeApp()
        app.launchArguments.append("-seed-frames")
        app.launch()
        XCTAssertTrue(app.buttons["capture.openRoll"].waitForExistence(timeout: 5))
        app.buttons["capture.openRoll"].tap()
        app.buttons["roll.select"].tap()
        let frames = app.buttons.matching(identifier: "roll.frame")
        let preview = app.buttons["roll.createReel"]
        frames.element(boundBy: 0).tap()
        XCTAssertFalse(preview.isEnabled)
        frames.element(boundBy: 1).tap()
        XCTAssertTrue(preview.isEnabled)
        recordScreen(app, "Reel selection")
        preview.tap()
        XCTAssertTrue(app.buttons["reel.frame.1"].waitForExistence(timeout: 5))
        app.buttons["reel.frame.1"].tap()
        XCTAssertTrue(app.buttons["reel.frame.1"].isSelected)
        app.buttons["GIF"].tap()
        XCTAssertTrue(app.buttons["Share GIF reel"].waitForExistence(timeout: 15))
        recordScreen(app, "GIF preview")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertTrue(preview.isEnabled)
    }

    @MainActor
    func testBrowseAndPinAFrame() {
        let app = makeApp()
        app.launchArguments.append("-seed-frames")
        app.launch()
        XCTAssertTrue(app.buttons["capture.openRoll"].waitForExistence(timeout: 5))
        app.buttons["capture.openRoll"].tap()
        let frames = app.buttons.matching(identifier: "roll.frame")
        XCTAssertTrue(frames.firstMatch.waitForExistence(timeout: 3))
        recordScreen(app, "Roll")
        frames.element(boundBy: 1).tap()
        let pin = app.buttons["frame.useGuide"]
        XCTAssertTrue(pin.waitForExistence(timeout: 3))
        recordScreen(app, "Frame browser")
        pin.tap()
        XCTAssertTrue(app.buttons["capture.toggleGuide"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["capture.overlay"].value as? String == "Pinned guide")
    }

    @MainActor
    private func recordScreen(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testGridToggleSurvivesTripToRoll() {
        let app = makeApp()
        app.launch()
        let grid = app.buttons["capture.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        let original = grid.value as? String
        grid.tap()
        app.buttons["capture.openRoll"].tap()
        app.buttons["roll.openCapture"].tap()
        XCTAssertTrue(grid.waitForExistence(timeout: 3))
        XCTAssertNotEqual(original, grid.value as? String)
        grid.tap()
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            makeApp().launch()
        }
    }

    @MainActor
    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("-ui-testing")
        return app
    }
}
