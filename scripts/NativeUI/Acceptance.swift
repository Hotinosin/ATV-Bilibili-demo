import XCTest
import UIKit

final class Acceptance: XCTestCase {
    @MainActor
    func testLoginPresentationFixture() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.LoginProbe")
        app.launch()
        XCTAssertTrue(app.staticTexts["账号登录"].waitForExistence(timeout: 10))
        let button = app.buttons["重新生成二维码"]
        XCTAssertTrue(button.exists)
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed)
        let qr = app.images["登录二维码"]
        XCTAssertTrue(qr.waitForExistence(timeout: 5))
        XCTAssertEqual(qr.frame.width, 540, accuracy: 1)
        XCTAssertEqual(qr.frame.height, 540, accuracy: 1)
        XCTAssertEqual(qr.frame.midX, 480, accuracy: 1)
        func qrPixels() -> Data? {
            let image = app.screenshot().image
            let scale = image.size.width / app.frame.width
            let rect = qr.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
            guard let cropped = image.cgImage?.cropping(to: rect) else { return nil }
            return UIImage(cgImage: cropped).pngData()
        }
        let before = qrPixels()
        XCTAssertNotNil(before)
        XCUIRemote.shared.press(.select)
        sleep(1)
        XCTAssertTrue(qr.exists)
        XCTAssertNotEqual(before, qrPixels())
        print("LOGIN FIXTURE\n\(app.debugDescription)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.terminate()
    }

    @MainActor
    func testLivePlaybackExit() throws {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        focus(app.cells.containing(.staticText, identifier: "关注").firstMatch, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["正在直播"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["正在直播"].isSelected)
        sleep(5)
        XCUIRemote.shared.press(.down)
        let room = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard room.exists else { throw XCTSkip("No followed live room available") }
        print("LIVE ROOM\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        sleep(15)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.cells.matching(NSPredicate(format: "label CONTAINS 'Show Danmu'")).firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
        print("LIVE PLAYBACK\n\(app.debugDescription)")
        for _ in 0..<6 {
            if app.buttons["正在直播"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        XCTAssertTrue(app.buttons["正在直播"].exists)
        sleep(15)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testPlaybackBackgroundReturn() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        focus(app.cells.containing(.staticText, identifier: "历史").firstMatch, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let video = app.cells.containing(.staticText, identifier: "在iPhone Duo的现场，我们却想聊聊A20 Pro｜ft.极客湾云飞，虽然但是张黑黑｜2026苹果秋季发布会现场特别播客").firstMatch
        XCTAssertTrue(video.exists)
        focus(video, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(10)
        for _ in 0..<3 {
            XCUIRemote.shared.press(.home)
            guard app.wait(for: .runningBackground, timeout: 15) else {
                XCTFail("Home did not background the application")
                return
            }
            app.activate()
            guard app.wait(for: .runningForeground, timeout: 20) else {
                add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
                XCTFail("Application did not return to foreground")
                return
            }
            XCUIRemote.shared.press(.down)
            sleep(1)
            XCTAssertTrue(app.otherElements["AXElapsedTime"].exists)
        }
        print("BACKGROUND RETURN\n\(app.debugDescription)")
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
    }

    @MainActor
    func testOrdinaryDanmuWithoutMask() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        func openSettings() {
            XCUIRemote.shared.press(.left)
            let settings = app.cells.containing(.staticText, identifier: "设置").firstMatch
            focus(settings, in: app)
            XCUIRemote.shared.press(.select)
        }
        openSettings()
        let mask = app.switches["智能防档弹幕"]
        for _ in 0..<30 {
            if mask.exists { break }
            XCUIRemote.shared.press(.down)
        }
        guard mask.exists else { XCTFail("Mask setting missing"); return }
        let original = mask.value as? String
        var danmuEnabled = false
        XCTAssertTrue(original == "0" || original == "1")
        defer {
            if danmuEnabled {
                XCUIRemote.shared.press(.down)
                sleep(1)
                let control = app.cells.matching(NSPredicate(format: "label CONTAINS 'Show Danmu'")).firstMatch
                if control.exists {
                    focus(control, in: app)
                    XCUIRemote.shared.press(.select)
                }
            }
            if original == "1" {
                app.launch()
                if app.buttons["网页端推荐"].waitForExistence(timeout: 20) {
                    openSettings()
                    for _ in 0..<30 {
                        if mask.exists { break }
                        XCUIRemote.shared.press(.down)
                    }
                    if mask.exists && mask.value as? String == "0" {
                        focus(mask, in: app)
                        XCUIRemote.shared.press(.select)
                    }
                    XCTAssertEqual(mask.value as? String, original)
                }
            }
        }
        if original == "1" {
            focus(mask, in: app)
            XCUIRemote.shared.press(.select)
            XCTAssertEqual(mask.value as? String, "0")
        }
        XCUIRemote.shared.press(.left)
        let history = app.cells.containing(.staticText, identifier: "历史").firstMatch
        focus(history, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let longVideo = app.cells.containing(.staticText, identifier: "在iPhone Duo的现场，我们却想聊聊A20 Pro｜ft.极客湾云飞，虽然但是张黑黑｜2026苹果秋季发布会现场特别播客").firstMatch
        for _ in 0..<12 {
            if longVideo.exists { break }
            XCUIRemote.shared.press(.down)
        }
        guard longVideo.exists else { XCTFail("Long video fixture missing"); return }
        focus(longVideo, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(2)
        let danmu = app.cells.matching(NSPredicate(format: "label CONTAINS 'Show Danmu'")).firstMatch
        guard danmu.exists else { XCTFail("Danmu control missing"); return }
        focus(danmu, in: app)
        XCUIRemote.shared.press(.select)
        danmuEnabled = true
        let start = app.otherElements["AXElapsedTime"].label
        print("ORDINARY DANMU START\n\(app.debugDescription)")
        for _ in 0..<60 {
            sleep(10)
            XCTAssertEqual(app.state, .runningForeground)
        }
        XCTAssertEqual(app.state, .runningForeground)
        XCUIRemote.shared.press(.down)
        sleep(1)
        let end = app.otherElements["AXElapsedTime"].label
        func seconds(_ value: String) -> Int {
            value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        XCTAssertGreaterThanOrEqual(seconds(end) - seconds(start), 550)
        focus(danmu, in: app)
        XCUIRemote.shared.press(.select)
        danmuEnabled = false
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        print("ORDINARY DANMU EXIT")
        sleep(30)
    }

    @MainActor
    func testAccountCancel() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let account = app.otherElements["账号，退出登录"]
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        focus(account, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        guard app.alerts.firstMatch.buttons.matching(identifier: "取消").allElementsBoundByIndex.contains(where: { $0.hasFocus }) else {
            XCTFail("Logout must default to Cancel")
            return
        }
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(account.exists)
    }

    @MainActor
    func testHistoryResume() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusFirstVideo(in: app) else { return }
        let title = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch.staticTexts.allElementsBoundByIndex.first { Int($0.label) == nil && $0.frame.height > 25 }!.label
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(65)
        XCUIRemote.shared.press(.down)
        sleep(2)
        let before = app.otherElements["AXElapsedTime"].label
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        sleep(2)
        XCUIRemote.shared.press(.left)
        let history = app.cells.containing(.staticText, identifier: "历史").firstMatch
        for _ in 0..<4 {
            if history.exists { break }
            XCUIRemote.shared.press(.left)
        }
        print("HISTORY ENTRY\n\(app.debugDescription)")
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        focus(history, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let record = app.cells.containing(.staticText, identifier: title).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 20))
        focus(record, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["继续播放"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(2)
        let after = app.otherElements["AXElapsedTime"].label
        func seconds(_ value: String) -> Int {
            value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        XCTAssertGreaterThan(seconds(before), 40)
        XCTAssertGreaterThanOrEqual(seconds(after), seconds(before) - 5)
        XCTAssertLessThanOrEqual(seconds(after), seconds(before) + 30)
        print("HISTORY RESUME \(before) -> \(after)")
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
    }

    @MainActor
    func testPlaybackSoak() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let history = app.cells.containing(.staticText, identifier: "历史").firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        focus(history, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let longVideo = app.cells.containing(.staticText, identifier: "在iPhone Duo的现场，我们却想聊聊A20 Pro｜ft.极客湾云飞，虽然但是张黑黑｜2026苹果秋季发布会现场特别播客").firstMatch
        for _ in 0..<12 {
            if longVideo.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(longVideo.exists)
        focus(longVideo, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(10)
        XCUIRemote.shared.press(.down)
        sleep(1)
        let start = app.otherElements["AXElapsedTime"].label
        print("SOAK REMAINING \(app.otherElements["AXRemainingTime"].label)")
        print("SOAK START\n\(app.debugDescription)")
        for _ in 0..<60 {
            sleep(10)
            XCTAssertEqual(app.state, .runningForeground)
        }
        XCUIRemote.shared.press(.down)
        sleep(1)
        let end = app.otherElements["AXElapsedTime"].label
        func seconds(_ value: String) -> Int {
            value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        XCTAssertGreaterThanOrEqual(seconds(end) - seconds(start), 550)
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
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
        guard focusFirstVideo(in: app) else { return }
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
    private func focusFirstVideo(in app: XCUIApplication) -> Bool {
        guard app.cells.firstMatch.waitForExistence(timeout: 20) else {
            XCTFail("Recommendation grid did not load")
            return false
        }
        XCUIRemote.shared.press(.down)
        let cell = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard cell.waitForExistence(timeout: 5) else {
            XCTFail("Down did not focus a video card")
            return false
        }
        return true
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
        let quality = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '最高画质'")).firstMatch
        focus(quality, in: app)
        XCUIRemote.shared.press(.select)
        print("SETTINGS OPTIONS\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons.matching(identifier: "1080p").firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.menu)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        for _ in 0..<15 { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(firstSwitch.exists)
        XCTAssertEqual(heading.frame, headingFrame)
        XCTAssertGreaterThanOrEqual(app.scrollViews.firstMatch.frame.minY, heading.frame.maxY + 24)
        XCTAssertTrue(app.staticTexts["设置"].firstMatch.exists)
    }
}
