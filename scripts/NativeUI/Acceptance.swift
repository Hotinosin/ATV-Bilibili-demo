import XCTest

final class Acceptance: XCTestCase {
    @MainActor
    func testPlaybackSoak() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(10)
        print("SOAK START\n\(app.debugDescription)")
        for _ in 0..<12 {
            sleep(10)
            XCTAssertEqual(app.state, .runningForeground)
        }
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        print("SOAK EXIT")
        sleep(30)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testSeasonNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let cinema = app.cells.containing(.staticText, identifier: "影视").firstMatch
        XCTAssertTrue(cinema.waitForExistence(timeout: 5))
        focus(cinema, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["电视剧"].waitForExistence(timeout: 10))
        for _ in 0..<2 { XCUIRemote.shared.press(.right) }
        XCUIRemote.shared.press(.select)
        sleep(4)
        let series = app.cells.containing(.staticText, identifier: "奇妙博物馆 第一季").firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 20))
        focus(series, in: app)
        XCUIRemote.shared.press(.select)
        sleep(4)
        print("SEASONS\n\(app.debugDescription)")
        let latest = app.buttons["第三季"]
        XCTAssertTrue(latest.exists)
        XCTAssertLessThan(latest.frame.minX, app.buttons["第一季"].frame.minX)
        focus(latest, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        XCTAssertTrue(app.buttons["第三季"].isSelected)
        let play = app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch
        XCTAssertTrue(play.exists)
        focus(play, in: app)
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(2)
        let episodes = app.cells.containing(.staticText, identifier: "视频选集").firstMatch
        XCTAssertTrue(episodes.waitForExistence(timeout: 10))
        focus(episodes, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCTAssertTrue(app.buttons["第三季"].exists)
        XCTAssertLessThan(app.buttons["第三季"].frame.minX, app.buttons["第一季"].frame.minX)
        print("SEASON PLAYBACK\n\(app.debugDescription)")
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testPlaybackNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        let play = app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        print("DETAIL\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCTAssertEqual(app.state, .runningForeground)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCUIRemote.shared.press(.down)
        sleep(1)
        print("PLAYBACK\n\(app.debugDescription)")
        let comments = app.cells.containing(.staticText, identifier: "评论").firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 5))
        focus(comments, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        sleep(2)
        print("COMMENTS\n\(app.debugDescription)")
        let comment = app.buttons.matching(NSPredicate(format: "hasFocus == true AND value CONTAINS '点赞'")).firstMatch
        XCTAssertTrue(comment.exists)
        XCUIRemote.shared.press(.select)
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.staticTexts["评论详情"].exists)
        print("COMMENT DETAIL\n\(app.debugDescription)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    private func focus(_ target: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<60 {
            if target.hasFocus { return }
            let current = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard current.exists else { XCTFail("No focused element"); return }
            if target.elementType == .staticText && current.frame.contains(CGPoint(x: target.frame.midX, y: target.frame.midY)) { return }
            let dy = target.frame.midY - current.frame.midY
            let dx = target.frame.midX - current.frame.midX
            if abs(dy) > 25 {
                XCUIRemote.shared.press(dy > 0 ? .down : .up)
            } else {
                XCUIRemote.shared.press(dx > 0 ? .right : .left)
            }
        }
        XCTFail("Remote focus did not reach \(target.label)")
    }

    @MainActor
    func testCinemaFilterFocusAndScrolling() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let cinema = app.cells.containing(.staticText, identifier: "影视").firstMatch
        XCTAssertTrue(cinema.waitForExistence(timeout: 5))
        focus(cinema, in: app)
        XCUIRemote.shared.press(.select)
        let subscribed = app.buttons["已订阅"]
        XCTAssertTrue(subscribed.waitForExistence(timeout: 10))
        let focusExpectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: subscribed)
        XCTAssertEqual(XCTWaiter.wait(for: [focusExpectation], timeout: 5), .completed)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        let score = app.buttons["最高评分"]
        XCTAssertTrue(score.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["播放数量"].isSelected)
        XCTAssertFalse(score.isSelected)
        focus(score, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(score.isSelected)
        let horror = app.buttons["恐怖"]
        XCTAssertTrue(horror.exists)
        focus(horror, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(horror.isSelected)
        XCTAssertTrue(score.isSelected)
        focus(app.buttons["全部重置"], in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(score.isSelected)
        XCTAssertFalse(horror.isSelected)
        for _ in 0..<10 { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(score.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testLaunchAndSettingsNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let settings = app.cells.containing(.staticText, identifier: "设置").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        focus(settings, in: app)
        XCUIRemote.shared.press(.select)
        print(app.debugDescription)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let firstSwitch = app.switches["启用投屏"]
        XCTAssertTrue(firstSwitch.waitForExistence(timeout: 10))
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: firstSwitch)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed)
        let heading = app.staticTexts.matching(identifier: "设置").allElementsBoundByIndex.first { $0.frame.midX > 500 }!
        XCTAssertLessThanOrEqual(heading.frame.maxY, 94)
        let headingFrame = heading.frame
        let icon = app.images.allElementsBoundByIndex.first { $0.frame.width == 560 }!
        XCTAssertEqual(icon.frame.midX, 480, accuracy: 1)
        XCTAssertEqual(icon.frame.midY, 540, accuracy: 1)
        for _ in 0..<15 { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(firstSwitch.exists)
        XCTAssertEqual(heading.frame, headingFrame)
        XCTAssertGreaterThanOrEqual(app.scrollViews.firstMatch.frame.minY, heading.frame.maxY + 24)
        XCTAssertTrue(app.staticTexts["设置"].firstMatch.exists)
    }
}
