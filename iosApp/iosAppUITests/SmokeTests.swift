// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Walks through the app against the real YouTube, so it can fail when YouTube blocks the network.
@MainActor
final class SmokeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTabs() {
        for name in ["Akış", "Ara", "Kitaplık", "Ayarlar"] {
            let tab = app.tabBars.buttons[name]
            XCTAssertTrue(tab.waitForExistence(timeout: 20), name)
            tab.tap()
            snapshot(name)
        }
    }

    func testSearchAndPlay() {
        app.tabBars.buttons["Ara"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("rick astley never gonna give you up\n")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Never Gonna'")).firstMatch
        let isFound = row.waitForExistence(timeout: 40)
        snapshot("search")
        XCTAssertTrue(isFound)
        row.tap()
        let audio = app.buttons["Yalnızca ses"].firstMatch
        let isOpen = audio.waitForExistence(timeout: 30)
        sleep(12)
        snapshot("player")
        XCTAssertTrue(isOpen)
        let failed = app.buttons["Yeniden dene"].exists
        app.swipeDown(velocity: .fast)
        sleep(2)
        snapshot("mini player")
        XCTAssertFalse(failed)
        XCTAssertTrue(app.buttons["Duraklat"].waitForExistence(timeout: 10), "not playing")
    }
}
