import XCTest
import UIKit

final class Acceptance: XCTestCase {
    @MainActor
    func testVideoCardHeldSelectOpensQuickActionsWithoutPlaying() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let cards = feedCards(in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 25))
        focus(cards.firstMatch, in: app)
        let selected = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let identity = selected.identifier
        XCUIRemote.shared.press(.select, forDuration: 1)
        let watchLater = app.buttons["切换稍后再看"]
        XCTAssertTrue(watchLater.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["收藏视频"].exists)
        XCTAssertTrue(app.buttons["不感兴趣"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons[identity].waitForExistence(timeout: 5), "Held Select must not also navigate to playback")
        let stayedOnCard = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[identity])
        XCTAssertEqual(XCTWaiter.wait(for: [stayedOnCard], timeout: 5), .completed,
                       "Closing the menu must restore the held card without another navigation")
        focus(app.buttons[identity], in: app)
        XCUIRemote.shared.press(.select, forDuration: 2)
        XCTAssertTrue(watchLater.waitForExistence(timeout: 15), "A second, longer hold must still open the menu")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "收藏视频")).count, 1)
        XCUIRemote.shared.press(.menu)
        focus(app.buttons[identity], in: app)
        XCUIRemote.shared.press(.select)
        let leftFeed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == false"), object: app.buttons[identity])
        XCTAssertEqual(XCTWaiter.wait(for: [leftFeed], timeout: 10), .completed, "Short Select must still open playback/detail")
    }

    @MainActor
    func testImmersivePreviewAutoCollapse() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let tab = app.buttons["沉浸推荐"]
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        focus(tab, in: app)
        XCUIRemote.shared.press(.select)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feedFlow.item.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25))
        XCUIRemote.shared.press(.down)
        let collapsed = app.buttons["feedFlow.collapsed"]
        XCTAssertTrue(collapsed.waitForExistence(timeout: 35), "Playing preview must automatically collapse its list")
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Automatic preview collapse and re-expansion"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testHiResAudioBadge() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        focus(sidebarMenu("搜索", in: app), in: app)
        XCUIRemote.shared.press(.select)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("BV15T421q7mj")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.result.video.'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        focus(result, in: app)
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        if play.waitForExistence(timeout: 2) {
            focus(play, in: app)
            XCUIRemote.shared.press(.select)
        }
        XCTAssertTrue(app.otherElements["AXElapsedTime"].waitForExistence(timeout: 25))
        XCUIRemote.shared.press(.playPause)
        let badge = app.staticTexts["Hi-Res 无损"]
        XCTAssertTrue(badge.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertGreaterThan(badge.frame.width, 0)
        XCTAssertTrue(app.frame.contains(badge.frame), "Noninteractive audio badge must stay within the screen")
        XCTAssertGreaterThan(badge.frame.minX, app.frame.midX)
        XCTAssertGreaterThan(badge.frame.minY, app.frame.maxY - app.frame.height * 0.15)
        let resolution = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+p'")).firstMatch
        XCTAssertTrue(resolution.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(resolution.frame.maxX, badge.frame.minX)
        XCTAssertEqual(resolution.frame.midY, badge.frame.midY, accuracy: 1)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Hi-Res audio badge"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testLayeredTabBackNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        focus(sidebarMenu("影视", in: app), in: app)
        XCUIRemote.shared.press(.select)
        let primary = app.buttons["已订阅"]
        let secondary = app.buttons["全部"]
        XCTAssertTrue(primary.waitForExistence(timeout: 10))
        XCTAssertTrue(secondary.waitForExistence(timeout: 10))
        focus(secondary, in: app)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.down)
        func expectFocus(_ element: XCUIElement) {
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hasFocus == true"), object: element)], timeout: 5), .completed)
        }
        XCUIRemote.shared.press(.menu)
        expectFocus(primary)
        XCUIRemote.shared.press(.menu)
        expectFocus(sidebarMenu("影视", in: app))
        XCTAssertTrue(primary.isSelected)
        XCTAssertTrue(secondary.isSelected)
    }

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
        try checkLivePlayback(observationSeconds: 0)
    }

    @MainActor
    func testLivePlaybackSoak() throws {
        try checkLivePlayback(observationSeconds: 600)
    }

    @MainActor
    private func checkLivePlayback(observationSeconds: UInt32) throws {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        focus(sidebarMenu("关注", in: app), in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["正在直播"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["正在直播"].isSelected)
        func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }
        var fromSearch = false
        let visibleRoom = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.feedCards(in: app).allElementsBoundByIndex.contains { $0.isHittable }
        }, object: nil)
        _ = XCTWaiter.wait(for: [visibleRoom], timeout: 20)
        var room = feedCards(in: app).allElementsBoundByIndex.first(where: { $0.isHittable })
            ?? feedCards(in: app).firstMatch
        if !room.exists || !room.isHittable {
            let liveTab = app.buttons["正在直播"]
            focus(liveTab, in: app)
            guard waitForFocus(liveTab) else { XCTFail("Live tab could not focus for fallback"); return }
            let search = sidebarMenu("搜索", in: app)
            for _ in 0..<6 {
                if search.exists { break }
                XCUIRemote.shared.press(.left)
                _ = search.waitForExistence(timeout: 1)
            }
            guard search.waitForExistence(timeout: 5) else { XCTFail("Search fallback menu missing"); return }
            focus(search, in: app)
            guard waitForFocus(search) else { XCTFail("Search menu focus failed"); return }
            XCUIRemote.shared.press(.select)
            let field = app.searchFields.firstMatch
            guard field.waitForExistence(timeout: 10) else { XCTFail("Search input missing"); return }
            field.typeText("游戏")
            room = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.result.live.'")).firstMatch
            guard room.waitForExistence(timeout: 25) else {
                print("LIVE FALLBACK NO RESULT\n\(app.debugDescription)")
                throw XCTSkip("Neither followed nor game-search live room available; live acceptance NOT completed")
            }
            fromSearch = true
        }
        print("LIVE TARGET BEFORE FOCUS \(room.identifier): \(room.label)\n\(app.debugDescription)")
        focus(room, in: app)
        guard waitForFocus(room) else {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Live target focus failure"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Live card exists but did not acquire focus\n\(app.debugDescription)")
            return
        }
        let roomIdentity = room.identifier
        let roomTitle = room.label
        print("LIVE ROOM\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        sleep(15)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCTAssertFalse(app.alerts.firstMatch.exists, "Search AX exposes no live_status; selected room must actually play, not present an error")
        XCTAssertTrue(app.cells.matching(NSPredicate(format: "label CONTAINS 'Show Danmu'")).firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
        print("LIVE PLAYBACK\n\(app.debugDescription)")
        if observationSeconds > 0 {
            // Live AVKit reports wall-clock HH:mm, unlike the VOD elapsed-time label.
            func clockMinutes(_ value: String) -> Int {
                value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            }
            let elapsed = app.otherElements["AXElapsedTime"]
            XCTAssertTrue(elapsed.exists)
            let before = clockMinutes(elapsed.label)
            for _ in 0..<(observationSeconds / 10) {
                sleep(10)
                guard app.state == .runningForeground, !app.alerts.firstMatch.exists else {
                    XCTFail("Live playback left foreground or presented an error")
                    return
                }
            }
            XCUIRemote.shared.press(.down)
            XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
            let after = clockMinutes(elapsed.label)
            let advancedMinutes = (after - before + 1440) % 1440
            XCTAssertGreaterThanOrEqual(advancedMinutes, Int(observationSeconds / 60) - 1)
            print("LIVE SOAK clock minutes \(before) -> \(after)")
        }
        let returnedRoom = app.buttons[roomIdentity]
        for _ in 0..<6 {
            if returnedRoom.exists && returnedRoom.hasFocus { break }
            XCUIRemote.shared.press(.menu)
            if waitForFocus(returnedRoom, timeout: 1) { break }
        }
        guard returnedRoom.waitForExistence(timeout: 10), waitForFocus(returnedRoom) else {
            XCTFail("Live return lost source card identity/focus: \(roomIdentity)")
            return
        }
        XCTAssertEqual(returnedRoom.label, roomTitle)
        if fromSearch {
            XCTAssertTrue(roomIdentity.hasPrefix("search.result.live."))
            XCTAssertTrue(app.searchFields.firstMatch.exists)
        } else {
            XCTAssertTrue(app.buttons["正在直播"].isSelected)
        }
        sleep(15)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testPlaybackBackgroundReturn() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusFirstVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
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
    private func ensurePlaybackRemaining(_ minimum: Int, in app: XCUIApplication) -> Bool {
        let remaining = app.otherElements["AXRemainingTime"]
        func seconds() -> Int {
            remaining.label.trimmingCharacters(in: CharacterSet(charactersIn: "-− "))
                .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        guard remaining.waitForExistence(timeout: 5) else {
            XCTFail("Playback remaining time unavailable: \(app.debugDescription)")
            return false
        }
        var preparedTimeline = false
        let rewindBudget = max(120, minimum / 5 + 30)
        for step in 0..<rewindBudget {
            if seconds() >= minimum { return true }
            // Playback can cross the threshold between snapshots; prepare only
            // after the same check that decides a rewind is needed.
            if !preparedTimeline {
                XCUIRemote.shared.press(.up)
                XCUIRemote.shared.press(.up)
                print("REWIND ENTRY FOCUS\n\(app.debugDescription)")
                preparedTimeline = true
            }
            let before = seconds()
            XCUIRemote.shared.press(.left)
            let rewound = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                remaining.exists && seconds() > before
            }, object: nil)
            guard XCTWaiter.wait(for: [rewound], timeout: 5) == .completed else {
                XCTFail("Remote rewind did not increase remaining time: \(app.debugDescription)")
                return false
            }
            if step % 20 == 0 {
                print("REWIND PROGRESS \(step + 1): \(before) -> \(seconds()), required=\(minimum)")
            }
        }
        XCTFail("Playback sample cannot provide \(minimum) seconds; remaining=\(remaining.label): \(app.debugDescription)")
        return false
    }

    @MainActor
    func testPlaybackObservationRewind() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20),
              focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Playback action missing"); return }
        focus(play, in: app)
        guard play.hasFocus else { XCTFail("Playback action not focused"); return }
        XCUIRemote.shared.press(.select)
        sleep(30)
        XCUIRemote.shared.press(.down)
        let remaining = app.otherElements["AXRemainingTime"]
        guard remaining.waitForExistence(timeout: 5) else { XCTFail("Remaining time missing"); return }
        let before = remaining.label.replacingOccurrences(of: "-", with: "")
            .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        guard ensurePlaybackRemaining(before + 15, in: app) else { return }
        XCTAssertEqual(app.state, .runningForeground)
        print("OBSERVATION REWIND \(before) -> \(remaining.label)")
        let afterRewind = remaining.label.replacingOccurrences(of: "-", with: "")
            .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        sleep(15)
        XCUIRemote.shared.press(.down)
        guard remaining.waitForExistence(timeout: 5) else { XCTFail("Remaining time missing after rewind"); return }
        let afterPlayback = remaining.label.replacingOccurrences(of: "-", with: "")
            .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        XCTAssertGreaterThanOrEqual(afterRewind - afterPlayback, 10, "Rewind must leave real playback advancing")
    }

    @MainActor
    func testOrdinaryDanmuWithoutMask() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        func openSettings() {
            XCUIRemote.shared.press(.left)
            let settings = sidebarMenu("设置", in: app)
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
        func focusDanmuControl() -> XCUIElement? {
            XCUIRemote.shared.press(.up)
            let settings = app.cells.matching(NSPredicate(format: "label == '播放设置'")).firstMatch
            guard settings.waitForExistence(timeout: 10) else { XCTFail("Playback menu missing"); return nil }
            // Seeking and opening the info panel leave AVKit at different focus levels.
            // Enter the native controls row before navigating horizontally.
            for _ in 0..<4 {
                let current = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if current.exists, current.elementType == .cell,
                   abs(current.frame.midY - settings.frame.midY) < 40 { break }
                XCUIRemote.shared.press(.up)
            }
            print("ORDINARY DANMU MENU ENTRY\n\(app.debugDescription)")
            focus(settings, in: app)
            guard settings.hasFocus else {
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Ordinary danmu playback menu focus failure"
                attachment.lifetime = .keepAlways
                add(attachment)
                XCTFail("Playback menu entry not focused\n\(app.debugDescription)")
                return nil
            }
            XCUIRemote.shared.press(.right)
            let control = app.cells.matching(NSPredicate(format: "label CONTAINS 'Show Danmu'")).firstMatch
            let arrival = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: control)
            guard XCTWaiter.wait(for: [arrival], timeout: 5) == .completed else {
                XCTFail("Adjacent danmu control not focused: \(app.debugDescription)")
                return nil
            }
            return control
        }
        XCTAssertTrue(original == "0" || original == "1")
        defer {
            if danmuEnabled {
                if focusDanmuControl() != nil {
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
                } else {
                    XCTFail("Could not reopen root to restore the original mask preference")
                }
            }
        }
        if original == "1" {
            focus(mask, in: app)
            XCUIRemote.shared.press(.select)
            XCTAssertEqual(mask.value as? String, "0")
        }
        // The persisted mask preference survives relaunch; start playback from
        // the established root entry, not a settings row's directional boundary.
        app.terminate()
        app.launch()
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20) else {
            XCTFail("Root missing after restarting for ordinary danmu playback")
            return
        }
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Playback action missing"); return }
        focus(play, in: app)
        guard play.hasFocus else { XCTFail("Playback action not focused"); return }
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        guard ensurePlaybackRemaining(1320, in: app) else { return }
        guard let danmu = focusDanmuControl() else { return }
        guard danmu.images["list.bullet.rectangle.fill"].exists || danmu.images["list.bullet.rectangle"].exists else {
            XCTFail("Danmu state icon unavailable"); return
        }
        if danmu.images["list.bullet.rectangle"].exists {
            XCUIRemote.shared.press(.select)
            danmuEnabled = true
        }
        XCTAssertTrue(danmu.images["list.bullet.rectangle.fill"].waitForExistence(timeout: 5), "Ordinary danmu must actually be enabled")
        let start = app.otherElements["AXElapsedTime"].label
        print("ORDINARY DANMU START\n\(app.debugDescription)")
        for _ in 0..<60 {
            sleep(10)
            XCTAssertEqual(app.state, .runningForeground)
        }
        XCTAssertEqual(app.state, .runningForeground)
        let elapsed = app.otherElements["AXElapsedTime"]
        for direction in [XCUIRemote.Button.up, .down, .up] {
            // Hidden AVKit controls may retain an existing but stale AX time value.
            XCUIRemote.shared.press(direction)
            sleep(1)
            if elapsed.waitForExistence(timeout: 5) { break }
        }
        guard elapsed.exists else {
            XCTFail("Elapsed time missing after ordinary danmu observation\n\(app.debugDescription)")
            return
        }
        let end = elapsed.label
        print("ORDINARY DANMU END \(start) -> \(end)\n\(app.debugDescription)")
        func seconds(_ value: String) -> Int {
            value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        XCTAssertGreaterThanOrEqual(seconds(end) - seconds(start), 550)
        if danmuEnabled, focusDanmuControl() != nil {
            XCUIRemote.shared.press(.select)
            danmuEnabled = false
        }
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        print("ORDINARY DANMU EXIT")
        sleep(30)
    }

    @MainActor
    func testSidebarLayoutAndFocus() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        let initialFocus = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
        print("INITIAL FOCUS\n\(initialFocus.debugDescription)")
        defer { app.terminate() }
        let tab = app.buttons["网页端推荐"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        XCTAssertTrue(tab.hasFocus)
        let collapsed = app.descendants(matching: .any).matching(identifier: "sidebar.collapsedTitle").firstMatch
        XCTAssertTrue(collapsed.exists)
        XCTAssertEqual(collapsed.frame.height, 64, accuracy: 1)
        XCUIRemote.shared.press(.left)
        let account = app.buttons["sidebar.account"]
        let panel = app.scrollViews["sidebar.panel"]
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        XCTAssertTrue(panel.exists)
        XCTAssertEqual(panel.frame.width, 320, accuracy: 1)
        XCTAssertGreaterThanOrEqual(panel.frame.minX, app.frame.minX + 20)
        XCTAssertLessThanOrEqual(panel.frame.maxY, app.frame.maxY - 20)
        focus(account, in: app)
        XCTAssertGreaterThanOrEqual(account.frame.minX, panel.frame.minX + 10)
        XCTAssertLessThanOrEqual(account.frame.maxX, panel.frame.maxX - 10)
        XCTAssertGreaterThanOrEqual(account.frame.minY, panel.frame.minY + 10)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(sidebarMenu("推荐", in: app).hasFocus)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCUIRemote.shared.press(.right)
        let returnedFocus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [returnedFocus], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(collapsed.exists)
    }

    @MainActor
    func testAccountCancel() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let account = app.buttons["sidebar.account"]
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
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        let title = "在iPhone Duo的现场，我们却想聊聊A20 Pro｜ft.极客湾云飞，虽然但是张黑黑｜2026苹果秋季发布会现场特别播客"
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        guard ensurePlaybackRemaining(180, in: app) else { return }
        print("HISTORY OBSERVATION ENTRY\n\(app.debugDescription)")
        sleep(65)
        XCUIRemote.shared.press(.down)
        sleep(2)
        let elapsed = app.otherElements["AXElapsedTime"]
        guard elapsed.waitForExistence(timeout: 5) else {
            XCTFail("History observation lost playback: \(app.debugDescription)")
            return
        }
        let before = elapsed.label
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        sleep(2)
        XCUIRemote.shared.press(.left)
        let history = sidebarMenu("历史", in: app)
        for _ in 0..<4 {
            if history.exists { break }
            XCUIRemote.shared.press(.left)
        }
        print("HISTORY ENTRY\n\(app.debugDescription)")
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        focus(history, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let historyTab = app.buttons["历史记录"]
        XCTAssertTrue(historyTab.waitForExistence(timeout: 10))
        print("HISTORY INITIAL FOCUS\n\(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).debugDescription)")
        XCTAssertTrue(historyTab.hasFocus, "Entering history must focus its top tab")
        XCUIRemote.shared.press(.down)
        let record = feedCards(in: app).matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 20))
        focus(record, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'detail.action.play' AND label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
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
    func testRepeatedPlaybackLifecycle() {
        checkRepeatedPlaybackLifecycle(recordAllocationStacks: false)
    }

    @MainActor
    func testRepeatedPlaybackAllocationStacks() {
        checkRepeatedPlaybackLifecycle(recordAllocationStacks: true)
    }

    @MainActor
    func testExtendedPlaybackLifecycle() {
        checkRepeatedPlaybackLifecycle(recordAllocationStacks: false, cycles: 10)
    }

    @MainActor
    private func checkRepeatedPlaybackLifecycle(recordAllocationStacks: Bool, cycles: Int = 3) {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        defer { app.terminate() }
        if recordAllocationStacks {
            app.launchEnvironment["MallocStackLogging"] = "1"
        }
        app.launch()
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20) else {
            XCTFail("Initial recommendation page missing")
            return
        }
        print("CYCLE STAGE initial \(Date().timeIntervalSince1970)")
        sleep(30)
        for cycle in 1...cycles {
            guard focusLongVideo(in: app) else { return }
            let selectedSource = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            let selectedSourceIdentity = selectedSource.identifier
            let selectedSourceTitle = selectedSource.label
            XCUIRemote.shared.press(.select)
            let play = app.buttons["detail.action.play"]
            guard play.waitForExistence(timeout: 20) else {
                XCTFail("Playback action missing in cycle \(cycle)")
                return
            }
            focus(play, in: app)
            XCUIRemote.shared.press(.select)
            sleep(8)
            XCUIRemote.shared.press(.down)
            sleep(2)
            let elapsed = app.otherElements["AXElapsedTime"]
            guard elapsed.exists else { XCTFail("Playback time missing"); return }
            guard ensurePlaybackRemaining(120, in: app) else { return }
            func seconds(_ value: String) -> Int {
                value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            }
            let start = seconds(elapsed.label)
            print("CYCLE RESUME \(cycle): \(start) seconds")
            print("CYCLE STAGE play\(cycle) \(Date().timeIntervalSince1970)")
            sleep(45)
            XCTAssertEqual(app.state, .runningForeground)
            XCUIRemote.shared.press(.down)
            guard elapsed.waitForExistence(timeout: 5) else { XCTFail("Playback time disappeared"); return }
            let advanced = seconds(elapsed.label) - start
            if advanced < 40 {
                print("CYCLE PROGRESS FAILURE \(cycle): start=\(start), end=\(elapsed.label)\n\(app.debugDescription)")
                let failureCapture = XCTAttachment(screenshot: app.screenshot())
                failureCapture.name = "Playback cycle \(cycle) progress failure"
                failureCapture.lifetime = .keepAlways
                add(failureCapture)
            }
            XCTAssertGreaterThanOrEqual(advanced, 40)
            let origin = app.buttons["历史记录"]
            let recommended = app.buttons["网页端推荐"]
            let sourceCard = app.buttons[selectedSourceIdentity]
            for _ in 0..<6 {
                if sourceCard.exists || origin.exists || recommended.exists { break }
                XCUIRemote.shared.press(.menu)
                if sourceCard.waitForExistence(timeout: 3) || origin.exists || recommended.exists { break }
            }
            guard sourceCard.exists || origin.exists || recommended.exists else { XCTFail("Cycle did not return to its browse page"); return }
            let returnedFocus = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            let focusedReturn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: returnedFocus)
            guard XCTWaiter.wait(for: [focusedReturn], timeout: 10) == .completed else {
                XCTFail("Cycle \(cycle) returned without focus: \(app.debugDescription)")
                return
            }
            XCTAssertEqual(returnedFocus.identifier, selectedSourceIdentity, "Cycle must restore the source content identity")
            XCTAssertEqual(returnedFocus.label, selectedSourceTitle, "Cycle must restore the source video, not its old rank")
            print("CYCLE RETURN FOCUS \(cycle): \(returnedFocus.debugDescription)")
            print("CYCLE STAGE idle\(cycle) \(Date().timeIntervalSince1970)")
            sleep(30)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor
    func testPlaybackSoak() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        let source = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard source.exists, !source.identifier.isEmpty else { XCTFail("Soak source identity missing"); return }
        let sourceIdentity = source.identifier
        let sourceTitle = source.label
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(10)
        checkPlaybackSoak(in: app, sourceIdentity: sourceIdentity, sourceTitle: sourceTitle)
    }

    @MainActor
    private func focusLongVideo(in app: XCUIApplication) -> Bool {
        let title = "在iPhone Duo的现场，我们却想聊聊A20 Pro｜ft.极客湾云飞，虽然但是张黑黑｜2026苹果秋季发布会现场特别播客"
        let visibleHistoryVideo = feedCards(in: app).matching(NSPredicate(format: "label == %@", title)).firstMatch
        if app.buttons["历史记录"].exists && visibleHistoryVideo.exists {
            focus(visibleHistoryVideo, in: app)
            return visibleHistoryVideo.hasFocus
        }
        XCUIRemote.shared.press(.left)
        let history = sidebarMenu("历史", in: app)
        guard history.waitForExistence(timeout: 5) else {
            XCTFail("History sidebar did not appear: \(app.debugDescription)")
            return false
        }
        focus(history, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        let longVideo = feedCards(in: app).matching(NSPredicate(format: "label == %@", title)).firstMatch
        for _ in 0..<12 {
            if longVideo.exists { break }
            XCUIRemote.shared.press(.down)
        }
        if longVideo.exists {
            focus(longVideo, in: app)
            return longVideo.hasFocus
        }
        // History is server-owned and can evict the fixture between test batches.
        let search = sidebarMenu("搜索", in: app)
        for _ in 0..<3 {
            if search.exists { break }
            XCUIRemote.shared.press(.menu)
            if search.waitForExistence(timeout: 1) { break }
        }
        guard search.waitForExistence(timeout: 5) else { XCTFail("Search menu missing"); return false }
        focus(search, in: app)
        XCUIRemote.shared.press(.select)
        let field = app.searchFields.firstMatch
        guard field.waitForExistence(timeout: 10) else { XCTFail("Search input missing"); return false }
        field.typeText("在iPhone Duo的现场")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.result.video.' AND label CONTAINS %@", "在iPhone Duo的现场")).firstMatch
        guard result.waitForExistence(timeout: 20) else { XCTFail("Long video fixture missing in search"); return false }
        focus(result, in: app)
        return result.hasFocus
    }

    @MainActor
    private func checkPlaybackSoak(in app: XCUIApplication, sourceIdentity: String, sourceTitle: String) {
        sleep(2)
        XCUIRemote.shared.press(.down)
        sleep(1)
        // User speed persists between tests; reserve 600 seconds at the maximum 2x rate.
        guard ensurePlaybackRemaining(1320, in: app) else { return }
        let start = app.otherElements["AXElapsedTime"].label
        let remaining = app.otherElements["AXRemainingTime"].label
        let remainingSeconds = remaining.replacingOccurrences(of: "-", with: "")
            .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        guard remainingSeconds >= 1200 else {
            XCTFail("Fixed playback fixture has insufficient remaining duration: \(remaining)")
            return
        }
        print("SOAK REMAINING \(remaining)")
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
        let returned = app.buttons[sourceIdentity]
        func reachedSourcePage() -> Bool {
            returned.exists && returned.label == sourceTitle &&
                !app.buttons["detail.action.play"].exists && !app.otherElements["AXElapsedTime"].exists
        }
        for _ in 0..<6 {
            if reachedSourcePage() { break }
            XCUIRemote.shared.press(.menu)
            let page = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reachedSourcePage() }, object: nil)
            if XCTWaiter.wait(for: [page], timeout: 3) == .completed { break }
        }
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: returned)
        guard reachedSourcePage(), XCTWaiter.wait(for: [restored], timeout: 10) == .completed else {
            XCTFail("Soak exit did not restore its source card: \(app.debugDescription)")
            return
        }
        XCTAssertEqual(returned.label, sourceTitle)
        print("SOAK EXIT")
        sleep(30)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testDetailSynopsisNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusFirstVideo(in: app) else { return }
        let synopsis = app.buttons["detail.synopsis"]
        for _ in 0..<8 {
            XCUIRemote.shared.press(.select)
            guard app.buttons["detail.action.play"].waitForExistence(timeout: 20) else {
                XCTFail("Recommendation detail did not finish loading")
                return
            }
            if synopsis.waitForExistence(timeout: 1) { break }
            // Recommendations are server-owned; empty descriptions intentionally have no button.
            XCUIRemote.shared.press(.menu)
            XCUIRemote.shared.press(.right)
        }
        guard synopsis.exists else {
            print("SYNOPSIS MISSING\n\(app.debugDescription)")
            XCTFail("Synopsis button missing from fixture details")
            return
        }
        let play = app.buttons["detail.action.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["detail.loading"].exists,
                       "Loaded detail must remove the loading overlay")
        XCTAssertTrue(play.hasFocus, "Initial detail focus must stay on play")
        for kind in ["like", "coin", "favorite", "dislike"] {
            let action = app.buttons["detail.action." + kind]
            XCTAssertTrue(action.exists)
            focus(action, in: app)
            XCTAssertTrue(action.hasFocus)
            XCTAssertGreaterThanOrEqual(action.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(action.frame.maxX, app.frame.maxX)
        }
        let coin = app.buttons["detail.action.coin"]
        if coin.value as? String == "未选中" {
            focus(coin, in: app)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.staticTexts["投币个数"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["1"].firstMatch.exists)
            XCTAssertTrue(app.buttons["取消"].firstMatch.exists)
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(coin.waitForExistence(timeout: 10))
            XCTAssertTrue(coin.hasFocus)
        }
        let favorite = app.buttons["detail.action.favorite"]
        if favorite.value as? String == "未选中" {
            focus(favorite, in: app)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.staticTexts["收藏"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["取消"].firstMatch.exists)
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(favorite.waitForExistence(timeout: 10))
            XCTAssertTrue(favorite.hasFocus)
            XCTAssertEqual(favorite.value as? String, "未选中")
        }
        focus(synopsis, in: app)
        XCTAssertTrue(synopsis.hasFocus)
        let uploadDate = app.staticTexts["detail.uploadDate"]
        let bvid = app.staticTexts["detail.bvid"]
        XCTAssertTrue(uploadDate.exists)
        XCTAssertTrue(bvid.exists)
        XCTAssertNotNil(uploadDate.label.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression))
        XCTAssertTrue(bvid.label.hasPrefix("BV"))
        XCTAssertGreaterThan(uploadDate.frame.width, 0)
        XCTAssertLessThanOrEqual(bvid.frame.maxX, app.frame.maxX)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["简介"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textViews.firstMatch.exists)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(synopsis.waitForExistence(timeout: 10))
        XCTAssertTrue(synopsis.hasFocus)
        let author = app.buttons["detail.author"]
        let follow = app.buttons["detail.follow"]
        XCTAssertTrue(author.exists)
        XCTAssertFalse(author.label.isEmpty)
        XCTAssertTrue(follow.exists)
        focus(follow, in: app)
        XCTAssertTrue(follow.hasFocus)
        XCTAssertGreaterThanOrEqual(follow.frame.minX, app.frame.minX)
        focus(author, in: app)
        XCTAssertTrue(author.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["upspace.sort"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(author.waitForExistence(timeout: 10))
        XCTAssertTrue(author.hasFocus)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testDetailFirstDownKeepsContext() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertTrue(play.hasFocus)
        print("DETAIL BEFORE DOWN \(play.frame)")
        XCUIRemote.shared.press(.down)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.collection.' OR identifier BEGINSWITH 'detail.related.' OR identifier BEGINSWITH 'detail.episode.'"))
        let focused = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: focused)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
        print("DETAIL AFTER DOWN \(focused.frame)\n\(app.debugDescription)")
        XCTAssertEqual(focused.frame.midY, app.frame.midY, accuracy: 80, "Focused video row must be centered")
        XCUIRemote.shared.press(.down)
        let recommendation = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.related.' AND hasFocus == true")).firstMatch
        let nextExpectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: recommendation)
        XCTAssertEqual(XCTWaiter.wait(for: [nextExpectation], timeout: 10), .completed)
        print("DETAIL RECOMMENDATION DOWN \(recommendation.frame)")
        XCTAssertEqual(recommendation.frame.midY, app.frame.midY, accuracy: 80)
        for _ in 0..<4 {
            XCUIRemote.shared.press(.right)
            let neighbor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.related.' AND hasFocus == true")).firstMatch
            let centered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                neighbor.exists && neighbor.isHittable && abs(neighbor.frame.midY - app.frame.midY) < 80
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [centered], timeout: 5), .completed, "Horizontal movement must keep recommendation focus centered")
            print("DETAIL HORIZONTAL FOCUS \(neighbor.frame)")
        }
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.up)
        let returnedAction = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.action.' AND hasFocus == true")).firstMatch
        let returnExpectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: returnedAction)
        XCTAssertEqual(XCTWaiter.wait(for: [returnExpectation], timeout: 5), .completed, "Up from right-side thumbnails must return through the preceding row to hero actions")
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testDetailLongTitleLayout() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "在iPhone Duo的现场")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(title.frame.width, 835, "Title must stay within the information card")
        XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX)
        let card = app.otherElements["detail.informationCard"]
        XCTAssertTrue(card.exists, "Information surfaces must share one SwiftUI card")
        XCTAssertTrue(app.scrollViews["detail.scroll"].exists, "Detail must use the shared SwiftUI scroll layout")
        let play = app.buttons["detail.action.play"]
        if !play.hasFocus { print("LONG TITLE FOCUS\n\(app.debugDescription)") }
        XCTAssertTrue(play.hasFocus)
        XCTAssertTrue(play.isHittable)
    }

    @MainActor
    func testDetailCommentsNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        let comments = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.comment.'"))
        let first = comments.firstMatch
        guard first.waitForExistence(timeout: 15) else { XCTFail("SwiftUI detail comments missing"); return }
        focus(first, in: app)
        XCTAssertTrue(first.hasFocus && first.isHittable)
        XCTAssertGreaterThanOrEqual(first.frame.minX, 0)
        XCTAssertLessThanOrEqual(first.frame.maxX, app.frame.maxX)
        XCTAssertLessThanOrEqual(first.frame.height, 110, "Comment preview must remain single-line compact")
        let initial = first.identifier
        XCUIRemote.shared.press(.down)
        let next = comments.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard next.exists && next.identifier != initial else { XCTFail("Comment list focus did not advance"); return }
        let selected = next.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["评论详情"].waitForExistence(timeout: 10))
        let fullReply = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'reply.full.'")).firstMatch
        XCTAssertTrue(fullReply.waitForExistence(timeout: 10))
        focus(fullReply, in: app)
        XCTAssertTrue(fullReply.hasFocus && fullReply.isHittable)
        XCTAssertGreaterThanOrEqual(fullReply.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(fullReply.frame.maxX, app.frame.maxX)
        XCTAssertTrue(String(describing: fullReply.value ?? "").contains("点赞"))
        let fullCapture = XCTAttachment(screenshot: app.screenshot())
        fullCapture.name = "SwiftUI full comment with timestamp and rich text"
        fullCapture.lifetime = .keepAlways
        add(fullCapture)
        XCUIRemote.shared.press(.menu)
        let restored = app.buttons[selected]
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        XCTAssertTrue(restored.hasFocus, "Returning must restore the selected preview focus")
        for _ in 0..<8 { XCUIRemote.shared.press(.down) }
        let scrolled = comments.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(scrolled.exists && scrolled.isHittable)
        XCTAssertGreaterThan(scrolled.frame.height, 0)
        XCTAssertGreaterThanOrEqual(scrolled.frame.minX, 0)
        XCTAssertLessThanOrEqual(scrolled.frame.maxX, app.frame.maxX)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testDetailRelatedGroups() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        XCTAssertTrue(play.isHittable, "Initial detail viewport must retain its play action")
        XCTAssertTrue(app.staticTexts["detail.heading.related"].exists)
        let collectionHeading = app.staticTexts["detail.heading.collection"]
        XCTAssertTrue(collectionHeading.exists)
        XCTAssertTrue(collectionHeading.label.hasPrefix("合集"))
        let collection = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.collection.'"))
        guard collection.firstMatch.waitForExistence(timeout: 10) else { XCTFail("SwiftUI detail collection missing"); return }
        let current = collection.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(current.exists, "Current collection item must be identified")
        focus(current, in: app)
        XCTAssertTrue(current.hasFocus && current.isHittable)
        XCUIRemote.shared.press(.left)
        let neighbor = collection.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard neighbor.exists && neighbor.identifier != current.identifier else {
            XCTFail("Detail collection neighbor focus missing"); return
        }
        let title = neighbor.label
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 20), "Selected collection must open its details")
        let related = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.related.'")).firstMatch
        XCTAssertTrue(related.waitForExistence(timeout: 10))
        focus(related, in: app)
        XCTAssertTrue(related.hasFocus && related.isHittable)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.related.' AND hasFocus == true")).firstMatch.exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testCollectionPanelSelection() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        focus(play, in: app)
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(1)
        XCUIRemote.shared.press(.down)
        let collection = app.cells.containing(.staticText, identifier: "合集").firstMatch
        guard collection.waitForExistence(timeout: 10) else { XCTFail("Collection tab missing"); return }
        focus(collection, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.episode.'"))
        guard cards.firstMatch.waitForExistence(timeout: 10) else { XCTFail("SwiftUI collection cards missing"); return }
        let selected = cards.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(selected.exists && selected.isHittable, "Current collection item must be positioned onscreen")
        XCTAssertTrue(selected.hasFocus, "Entering the panel must focus the current collection item")
        focus(selected, in: app)
        XCTAssertTrue(selected.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(selected.isSelected, "Selecting the current item must not replace playback")
        let old = selected.identifier
        let index = Int(old.split(separator: ".").last ?? "") ?? 0
        XCUIRemote.shared.press(index > 0 ? .left : .right)
        let next = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard next.exists && next.identifier != old else {
            print(app.debugDescription)
            XCTFail("Collection focus did not move to an existing neighbor"); return
        }
        let nextTitle = next.label
        XCUIRemote.shared.press(.select)
        // The default collection action opens details; direct-play is a user preference.
        if play.waitForExistence(timeout: 5) {
            focus(play, in: app)
            XCUIRemote.shared.press(.select)
        }
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(1)
        XCUIRemote.shared.press(.down)
        guard collection.waitForExistence(timeout: 10) else { XCTFail("Collection tab lost after switch"); return }
        focus(collection, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        let switched = cards.matching(NSPredicate(format: "selected == true AND label == %@", nextTitle)).firstMatch
        if !switched.waitForExistence(timeout: 10) {
            print("COLLECTION SWITCH expected: \(nextTitle)\n\(app.debugDescription)")
            XCTFail("Switched collection item was not retained as current")
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testSeasonNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let cinema = sidebarMenu("影视", in: app)
        XCTAssertTrue(cinema.waitForExistence(timeout: 5))
        focus(cinema, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["电视剧"].waitForExistence(timeout: 10))
        let primaryFocus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons["已订阅"])
        XCTAssertEqual(XCTWaiter.wait(for: [primaryFocus], timeout: 5), .completed, app.debugDescription)
        for _ in 0..<2 { XCUIRemote.shared.press(.right) }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["电视剧"].isSelected, app.debugDescription)
        sleep(4)
        let series = feedCards(in: app).matching(NSPredicate(format: "label == %@", "奇妙博物馆 第一季")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 20), app.debugDescription)
        focus(series, in: app)
        XCUIRemote.shared.press(.select)
        sleep(4)
        print("SEASONS\n\(app.debugDescription)")
        let latest = app.buttons["第三季"]
        XCTAssertTrue(latest.exists)
        let episodeHeading = app.staticTexts["detail.heading.episodes"]
        XCTAssertTrue(episodeHeading.exists)
        XCTAssertEqual(episodeHeading.label, "视频选集")
        XCTAssertGreaterThanOrEqual(episodeHeading.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(episodeHeading.frame.maxX, app.frame.maxX)
        XCTAssertLessThan(latest.frame.minX, app.buttons["第一季"].frame.minX)
        focus(latest, in: app)
        XCUIRemote.shared.press(.select)
        sleep(3)
        XCTAssertTrue(app.buttons["第三季"].isSelected)
        let detailEpisodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.episode.'"))
        XCTAssertTrue(detailEpisodes.firstMatch.waitForExistence(timeout: 10))
        let range = app.buttons["detail.range.20"]
        print("DETAIL EPISODE RANGE AVAILABLE: \(range.exists)")
        if range.exists {
            focus(range, in: app)
            XCUIRemote.shared.press(.select)
            XCUIRemote.shared.press(.down)
            let rangedEpisode = detailEpisodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            XCTAssertTrue(rangedEpisode.isHittable)
            let rangedIndex = Int(rangedEpisode.value as? String ?? "") ?? -1
            XCTAssertTrue((20..<40).contains(rangedIndex), "Range selection must position its actual original episode indices")
            focus(app.buttons["detail.range.0"], in: app)
            XCUIRemote.shared.press(.select)
        }
        let detailCurrent = detailEpisodes.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(detailCurrent.exists)
        focus(detailCurrent, in: app)
        XCTAssertTrue(detailCurrent.hasFocus)
        XCUIRemote.shared.press(.right)
        let nextEpisode = detailEpisodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(nextEpisode.exists)
        XCTAssertNotEqual(nextEpisode.identifier, detailCurrent.identifier)
        let selectedTitle = nextEpisode.label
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
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.episode.'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        let current = cards.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(current.exists && current.isHittable)
        XCTAssertEqual(current.label, selectedTitle, "Playback sequence must retain the exact episode selected in details")
        focus(current, in: app)
        XCTAssertTrue(current.hasFocus)
        XCUIRemote.shared.press(.right)
        XCTAssertNotEqual(cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier, current.identifier)
        focus(app.buttons["第一季"], in: app)
        XCTAssertTrue(app.buttons["第一季"].hasFocus)
        XCUIRemote.shared.press(.select)
        let loadingCapture = XCTAttachment(screenshot: app.screenshot())
        loadingCapture.name = "Actual season handoff loading"
        loadingCapture.lifetime = .keepAlways
        add(loadingCapture)
        sleep(8)
        XCTAssertEqual(app.state, .runningForeground, "Season handoff must not crash")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.otherElements["AXElapsedTime"].waitForExistence(timeout: 10), "Changed season must begin real playback")
        let updatedEpisodes = app.cells.containing(.staticText, identifier: "视频选集").firstMatch
        XCTAssertTrue(updatedEpisodes.waitForExistence(timeout: 10))
        focus(updatedEpisodes, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["第一季"].waitForExistence(timeout: 10))
        let firstSeasonSelected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["第一季"])
        XCTAssertEqual(XCTWaiter.wait(for: [firstSeasonSelected], timeout: 10), .completed)
        let firstSeasonEpisode = cards.firstMatch
        XCTAssertTrue(firstSeasonEpisode.waitForExistence(timeout: 10))
        focus(firstSeasonEpisode, in: app)
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.otherElements["AXElapsedTime"].waitForExistence(timeout: 10), "Changed season must begin real playback")
        print("SEASON PLAYBACK\n\(app.debugDescription)")
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testPlaybackNavigation() {
        defer { XCUIApplication(bundleIdentifier: "com.popsand.Bili").terminate() }
        checkPlaybackNavigation(observationSeconds: 0)
    }

    @MainActor
    func testOnlineCountOverlay() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        focus(play, in: app)
        XCUIRemote.shared.press(.select)
        let count = app.staticTexts["player.onlineCount"]
        guard count.waitForExistence(timeout: 25) else {
            XCTFail("Online count did not become visible\n\(app.debugDescription)")
            return
        }
        let populated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "人同时在看"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [populated], timeout: 20), .completed,
                       "Online request must populate the visible overlay: \(count.label)")
        XCTAssertFalse(count.hasFocus)
        XCTAssertGreaterThanOrEqual(count.frame.minX, app.frame.minX + 15)
        XCTAssertLessThanOrEqual(count.frame.minX, app.frame.minX + 30)
        XCTAssertLessThanOrEqual(count.frame.maxY, app.frame.maxY - 10)
        XCTAssertGreaterThanOrEqual(count.frame.maxY, app.frame.maxY - 60)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "SwiftUI online count corner placement"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testDebugOverlayToggle() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        focus(play, in: app)
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.right)
        let settings = app.cells.matching(NSPredicate(format: "label == '播放设置'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        focus(settings, in: app)
        XCUIRemote.shared.press(.select)
        let debug = app.cells.matching(NSPredicate(format: "label == 'Debug' OR label BEGINSWITH 'Debug,'")).firstMatch
        guard debug.waitForExistence(timeout: 5) else {
            XCTFail("Debug menu missing\n\(app.debugDescription)")
            return
        }
        focus(debug, in: app)
        XCUIRemote.shared.press(.select)
        let overlay = app.staticTexts["player.debugOverlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 10))
        XCTAssertFalse(overlay.hasFocus)
        XCTAssertGreaterThan(overlay.frame.height, 26)
        XCTAssertLessThanOrEqual(overlay.frame.maxX, app.frame.maxX - 10)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "SwiftUI multiline debug overlay"
        attachment.lifetime = .keepAlways
        add(attachment)
        // AVKit restores the presenting settings cell after the menu action.
        focus(settings, in: app)
        guard settings.hasFocus else { return }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(debug.waitForExistence(timeout: 5))
        focus(debug, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(overlay.exists, "Disabling Debug must hide the overlay")
    }

    @MainActor
    func testDiscoveryPanelFocus() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusFirstVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCUIRemote.shared.press(.down)
        let related = app.cells.containing(.staticText, identifier: "相关视频").firstMatch
        guard related.waitForExistence(timeout: 10) else { XCTFail("Related tab missing"); return }
        focus(related, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.discovery.'"))
        guard cards.firstMatch.waitForExistence(timeout: 15) else { XCTFail("Related cards missing"); return }
        focus(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.hasFocus)
        if cards.count > 1 {
            let origin = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            let originX = origin.frame.midX
            let next = cards.allElementsBoundByIndex
                .filter { $0.frame.midX > originX }
                .min { $0.frame.midX < $1.frame.midX }
            guard let next else { XCTFail("No related card to the right"); return }
            let nextIdentifier = next.identifier
            XCUIRemote.shared.press(.right)
            let second = app.buttons[nextIdentifier]
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: second)
            XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed, app.debugDescription)
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testFavoriteDrawerNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let favorite = sidebarMenu("收藏", in: app)
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        focus(favorite, in: app)
        XCUIRemote.shared.press(.select)
        let folder = app.buttons["category.option.0"]
        let foldersTab = app.buttons["收藏夹"]
        let collectionsTab = app.buttons["我追的合集"]
        XCTAssertTrue(foldersTab.waitForExistence(timeout: 10))
        XCTAssertTrue(collectionsTab.exists)
        guard folder.waitForExistence(timeout: 25) else {
            XCTFail("Favorite folder drawer failed to load")
            return
        }
        focus(folder, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(folder.isSelected)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 25))
        XCUIRemote.shared.press(.right)
        let video = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        if !video.exists { print("FAVORITE FOCUS\n\(app.debugDescription)") }
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.left)
        sleep(1)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category.option.' AND hasFocus == true")).firstMatch.exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: foldersTab)], timeout: 5), .completed)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(collectionsTab.isSelected)
        XCTAssertTrue(folder.waitForExistence(timeout: 30))
        XCTAssertNotEqual(folder.label, "该合集已失效", "Playable collection metadata must restore its real title")
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: favorite)], timeout: 5), .completed)
    }

    @MainActor
    func testCategoryDrawerNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let ranking = sidebarMenu("排行榜", in: app)
        XCTAssertTrue(ranking.waitForExistence(timeout: 10))
        focus(ranking, in: app)
        XCUIRemote.shared.press(.select)
        let first = app.buttons["category.option.0"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        focus(first, in: app)
        XCTAssertTrue(first.hasFocus)
        XCUIRemote.shared.press(.down)
        let second = app.buttons["category.option.1"]
        XCTAssertTrue(second.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(second.isSelected)
        XCUIRemote.shared.press(.right)
        sleep(2)
        XCTAssertTrue(feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists)
        XCUIRemote.shared.press(.left)
        sleep(1)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category.option.' AND hasFocus == true")).firstMatch.exists)
    }

    @MainActor
    private func additionalWait(_ condition: @escaping () -> Bool, _ message: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed else {
            XCTFail(message)
            return false
        }
        return true
    }

    @MainActor
    private func additionalSelect(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        guard target.waitForExistence(timeout: 20) else { XCTFail("Target missing"); return false }
        focus(target, in: app)
        guard additionalWait({ target.hasFocus }, "Target never acquired focus: \(target.identifier)") else { return false }
        XCUIRemote.shared.press(.select)
        return true
    }

    @MainActor
    private func additionalPaginateAndReturn(in app: XCUIApplication) -> Bool {
        guard focusFirstVideo(in: app) else { return false }
        let grid = app.scrollViews["feed.grid"]
        guard let initial = Int(grid.value as? String ?? ""), initial > 0 else {
            XCTFail("Nonempty initial loaded count missing")
            return false
        }
        for _ in 0..<60 {
            XCUIRemote.shared.press(.down)
            guard additionalWait({
                self.feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
            }, "Pagination lost card focus") else { return false }
            if (Int(grid.value as? String ?? "") ?? 0) > initial { break }
        }
        guard additionalWait({ (Int(grid.value as? String ?? "") ?? 0) > initial },
                             "Pagination did not exceed initial \(initial) items") else { return false }
        let card = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        let identity = card.identifier
        let title = card.label
        guard additionalSelect(card, in: app),
              app.buttons["detail.action.play"].waitForExistence(timeout: 20) else {
            XCTFail("Paginated card did not open detail")
            return false
        }
        XCUIRemote.shared.press(.menu)
        let returned = app.buttons[identity]
        guard additionalWait({ returned.exists && returned.hasFocus }, "Return lost card identity/focus") else { return false }
        XCTAssertEqual(returned.label, title)
        XCTAssertGreaterThan(Int(grid.value as? String ?? "") ?? 0, initial)
        print("ADDITIONAL PAGINATION \(initial) -> \(grid.value ?? "unknown"), return \(identity)")
        return true
    }

    @MainActor
    func testHotPaginationAndDetailIdentity() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20) else { XCTFail("Root missing"); return }
        XCUIRemote.shared.press(.left)
        guard additionalSelect(sidebarMenu("热门", in: app), in: app),
              additionalSelect(app.buttons["热门视频"], in: app) else { return }
        guard additionalPaginateAndReturn(in: app) else { return }
        XCTAssertTrue(app.buttons["热门视频"].isSelected)
    }

    @MainActor
    func testUpSpaceSortPaginationWithoutRelationMutation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20) else { XCTFail("Root missing"); return }
        XCUIRemote.shared.press(.left)
        guard additionalSelect(sidebarMenu("关注", in: app), in: app),
              additionalSelect(app.buttons["关注UP"], in: app) else { return }
        XCUIRemote.shared.press(.down)
        let users = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'following.user.'"))
        guard additionalSelect(users.firstMatch, in: app) else { return }
        let sort = app.buttons["upspace.sort"]
        guard sort.waitForExistence(timeout: 20) else { XCTFail("Space header missing"); return }
        XCTAssertEqual(sort.label, "按最新发布排序")
        let follow = app.buttons["upspace.follow"]
        let block = app.buttons["upspace.block"]
        guard follow.waitForExistence(timeout: 20), block.exists else {
            XCTFail("Need an accessible, unblocked UP with enough videos for both pagination checks")
            return
        }
        let followLabel = follow.label
        let blockLabel = block.label
        XCTAssertEqual(blockLabel, "加入黑名单")
        // Header actions sit above the rightmost column; Up from column one
        // has no geometrically aligned native focus candidate.
        guard additionalSelectHeaderColumn(in: app) else { return }
        for button in [follow, block] {
            focus(button, in: app)
            guard additionalWait({ button.hasFocus }, "Relation button did not focus") else { return }
            // Never Select: either button immediately sends a real relationship POST.
        }
        guard additionalPaginateAndReturn(in: app) else { return }
        guard additionalSelectHeaderColumn(in: app) else { return }
        guard additionalSelect(sort, in: app),
              additionalWait({ sort.label == "按播放量排序" }, "Sort label did not switch") else { return }
        // Public AX has no request generation/loading marker. This verifies the
        // displayed mode and subsequent growth, not the exact request order/cursor.
        guard feedCards(in: app).firstMatch.waitForExistence(timeout: 25),
              additionalPaginateAndReturn(in: app) else { return }
        guard additionalSelectHeaderColumn(in: app) else { return }
        guard additionalSelect(sort, in: app),
              additionalWait({ sort.label == "按最新发布排序" }, "Latest order not restored") else { return }
        XCTAssertEqual(follow.label, followLabel)
        XCTAssertEqual(block.label, blockLabel)
    }

    @MainActor
    private func additionalSelectHeaderColumn(in app: XCUIApplication) -> Bool {
        let first = app.buttons["feed.item.1"]
        for _ in 0..<20 {
            if first.exists && first.frame.minY > 0 { break }
            XCUIRemote.shared.press(.up)
        }
        guard first.waitForExistence(timeout: 10) else {
            XCTFail("Could not return to the first video row")
            return false
        }
        focus(first, in: app)
        let row = feedCards(in: app).allElementsBoundByIndex.filter {
            abs($0.frame.minY - first.frame.minY) < 30
        }
        guard let rightmost = row.max(by: { $0.frame.midX < $1.frame.midX }) else {
            XCTFail("Header navigation needs a visible first row")
            return false
        }
        focus(rightmost, in: app)
        return additionalWait({ rightmost.hasFocus }, "Could not align beneath header actions")
    }

    @MainActor
    func testMobileRecommendationPaginationAndDetailReturn() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let web = app.buttons["网页端推荐"]
        guard web.waitForExistence(timeout: 20) else {
            XCTFail("Recommendation tabs did not appear")
            return
        }
        let mobile = app.buttons["移动端推荐"]
        XCTAssertTrue(mobile.exists)
        focus(mobile, in: app)
        XCTAssertTrue(mobile.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(mobile.isSelected)
        guard focusFirstVideo(in: app) else { return }
        let grid = app.scrollViews["feed.grid"]
        guard let before = Int(grid.value as? String ?? ""), before > 0 else {
            XCTFail("Mobile recommendation did not expose a nonempty loaded-item count")
            return
        }
        for _ in 0..<35 {
            XCUIRemote.shared.press(.down)
            if (Int(grid.value as? String ?? "") ?? 0) > before { break }
        }
        let grew = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (Int(grid.value as? String ?? "") ?? 0) > before
        }, object: grid)
        guard XCTWaiter.wait(for: [grew], timeout: 25) == .completed else {
            XCTFail("Mobile recommendation never loaded beyond its initial \(before) items; pagination is not verified")
            return
        }
        let current = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard current.waitForExistence(timeout: 5) else {
            XCTFail("Mobile pagination lost card focus")
            return
        }
        let identity = current.identifier
        let title = current.label
        XCUIRemote.shared.press(.select)
        guard app.buttons["detail.action.play"].waitForExistence(timeout: 20) else {
            XCTFail("Mobile recommendation selection did not open detail")
            return
        }
        XCUIRemote.shared.press(.menu)
        let returned = app.buttons[identity]
        XCTAssertTrue(returned.waitForExistence(timeout: 10))
        XCTAssertEqual(returned.label, title)
        XCTAssertTrue(returned.hasFocus, "Detail return must restore the selected mobile card")
        XCTAssertTrue(mobile.isSelected)
        XCTAssertGreaterThan(Int(grid.value as? String ?? "") ?? 0, before)
        print("MOBILE PAGINATION verified \(before) -> \(grid.value ?? "unknown"), detail return \(identity)")
    }

    @MainActor
    func testHistoryWatchLaterNavigationWithoutMutation() throws {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        guard app.buttons["网页端推荐"].waitForExistence(timeout: 20) else {
            XCTFail("Root recommendation tabs did not appear")
            return
        }
        XCUIRemote.shared.press(.left)
        let history = sidebarMenu("历史", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        focus(history, in: app)
        XCTAssertTrue(history.hasFocus)
        XCUIRemote.shared.press(.select)
        let records = app.buttons["历史记录"]
        guard records.waitForExistence(timeout: 20) else {
            XCTFail("History sub-tabs did not appear")
            return
        }
        let later = app.buttons["稍后再看"]
        XCTAssertTrue(later.exists)
        focus(later, in: app)
        XCTAssertTrue(later.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(later.isSelected)
        guard app.scrollViews["feed.grid"].waitForExistence(timeout: 20) else {
            XCTFail("Watch-later grid did not appear")
            return
        }
        guard feedCards(in: app).firstMatch.waitForExistence(timeout: 25) else {
            throw XCTSkip("Watch-later entry reached, but no cards appeared (empty account or unavailable data; UI does not distinguish them). List/detail/return acceptance NOT completed.")
        }
        XCUIRemote.shared.press(.down)
        let card = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard card.waitForExistence(timeout: 5) else {
            XCTFail("Watch-later grid did not accept card focus")
            return
        }
        let identity = card.identifier
        let title = card.label
        XCUIRemote.shared.press(.select)
        guard app.buttons["detail.action.play"].waitForExistence(timeout: 20) else {
            XCTFail("Watch-later selection did not open detail")
            return
        }
        // Do not start playback or invoke the destructive long-press action.
        XCUIRemote.shared.press(.menu)
        let returned = app.buttons[identity]
        XCTAssertTrue(returned.waitForExistence(timeout: 10))
        XCTAssertEqual(returned.label, title)
        XCTAssertTrue(returned.hasFocus, "Detail return must restore the watch-later card")
        XCTAssertTrue(later.isSelected)
        XCUIRemote.shared.press(.up)
        let laterFocused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: later)
        guard XCTWaiter.wait(for: [laterFocused], timeout: 5) == .completed else {
            XCTFail("Watch-later card did not return focus to its top tab")
            return
        }
        XCUIRemote.shared.press(.left)
        let recordsFocused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: records)
        guard XCTWaiter.wait(for: [recordsFocused], timeout: 5) == .completed else {
            XCTFail("Left within history tabs must reach History, not the sidebar")
            return
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(records.isSelected)
        print("WATCH LATER verified entry, detail return and history sub-tab return without mutation")
    }

    @MainActor
    func testFeedFirstColumnLeftBoundary() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let tab = app.buttons["网页端推荐"]
        guard tab.waitForExistence(timeout: 20) else { XCTFail("Root missing"); return }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: tab)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed else { XCTFail("Initial tab focus missing"); return }
        checkFeedFirstColumnLeftBoundary(in: app, menuTitle: "推荐")
    }

    @MainActor
    func testHistoryFirstColumnLeftBoundary() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let tab = app.buttons["网页端推荐"]
        guard tab.waitForExistence(timeout: 20) else { XCTFail("Root missing"); return }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: tab)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed else { XCTFail("Initial tab focus missing"); return }
        XCUIRemote.shared.press(.left)
        let history = sidebarMenu("历史", in: app)
        guard history.waitForExistence(timeout: 10) else { XCTFail("History menu missing"); return }
        focus(history, in: app)
        guard history.hasFocus else { XCTFail("History menu focus missing"); return }
        XCUIRemote.shared.press(.select)
        guard app.buttons["历史记录"].waitForExistence(timeout: 20) else { XCTFail("History tab missing"); return }
        checkFeedFirstColumnLeftBoundary(in: app, menuTitle: "历史")
    }

    @MainActor
    private func checkFeedFirstColumnLeftBoundary(in app: XCUIApplication, menuTitle: String) {
        guard feedCards(in: app).firstMatch.waitForExistence(timeout: 20) else { XCTFail("Feed missing"); return }
        let ordered = feedCards(in: app).allElementsBoundByIndex.sorted {
            if abs($0.frame.minY - $1.frame.minY) > 40 { return $0.frame.minY < $1.frame.minY }
            return $0.frame.minX < $1.frame.minX
        }
        guard ordered.count > 1 else { XCTFail("Second card missing"); return }
        let first = app.buttons[ordered[0].identifier]
        let second = app.buttons[ordered[1].identifier]
        focus(second, in: app)
        guard second.hasFocus else { XCTFail("Second card focus missing"); return }
        XCUIRemote.shared.press(.left)
        let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: first)
        guard XCTWaiter.wait(for: [arrived], timeout: 5) == .completed else {
            XCTFail("Internal left move must focus the first card, not the sidebar\n\(app.debugDescription)")
            return
        }
        XCUIRemote.shared.press(.left)
        let menu = sidebarMenu(menuTitle, in: app)
        let exited = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [exited], timeout: 5), .completed)
    }

    @MainActor
    func testFeedGridPaginationAndFocus() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let tab = app.buttons["网页端推荐"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        XCTAssertTrue(tab.hasFocus)
        guard focusFirstVideo(in: app) else { return }
        let initial = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch.label
        let firstCard = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertGreaterThanOrEqual(firstCard.frame.minX, app.frame.minX + 40)
        XCTAssertLessThanOrEqual(firstCard.frame.maxX, app.frame.maxX - 40)
        XCTAssertGreaterThanOrEqual(firstCard.frame.minY, tab.frame.maxY + 20,
                                   "The first thumbnail must leave room below the top tabs")
        XCUIRemote.shared.press(.right)
        XCTAssertNotEqual(feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch.label, initial)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 10))
        let grid = app.scrollViews["feed.grid"]
        let before = Int(grid.value as? String ?? "") ?? 0
        XCTAssertGreaterThan(before, 0)
        for _ in 0..<22 { XCUIRemote.shared.press(.down) }
        sleep(3)
        let after = Int(grid.value as? String ?? "") ?? 0
        XCTAssertGreaterThan(after, before, "Scrolling past the initial grid must load another page")
        let current = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(current.exists)
        print("FEED PAGINATION loaded \(before) -> \(after), focused \(current.identifier)")
        XCUIRemote.shared.press(.menu)
        sleep(1)
        XCUIRemote.shared.press(.up)
        print("FEED TOP ROUTE\n\(app.debugDescription)")
        XCTAssertTrue(tab.hasFocus)
    }

    @MainActor
    func testSearchResultsNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let search = sidebarMenu("搜索", in: app)
        guard search.waitForExistence(timeout: 5) else { XCTFail("Search menu missing"); return }
        focus(search, in: app)
        XCUIRemote.shared.press(.select)
        let field = app.searchFields.firstMatch
        guard field.waitForExistence(timeout: 10) else { XCTFail("Native search input missing"); return }
        field.typeText("Swift")
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.result.video.'"))
        guard cards.firstMatch.waitForExistence(timeout: 20) else {
            print(app.debugDescription)
            XCTFail("SwiftUI search results missing"); return
        }
        focus(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.hasFocus)
        if cards.count > 1 {
            XCUIRemote.shared.press(.right)
            XCTAssertTrue(cards.element(boundBy: 1).hasFocus)
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testFollowingUsersNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let follows = sidebarMenu("关注", in: app)
        guard follows.waitForExistence(timeout: 5) else { XCTFail("Following menu missing"); return }
        focus(follows, in: app)
        XCUIRemote.shared.press(.select)
        let users = app.buttons["关注UP"]
        guard users.waitForExistence(timeout: 10) else { XCTFail("Following tab missing"); return }
        focus(users, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'following.user.'"))
        guard cards.firstMatch.waitForExistence(timeout: 15) else { XCTFail("Following users missing"); return }
        focus(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.hasFocus)
        if cards.count > 1 {
            XCUIRemote.shared.press(.right)
            XCTAssertTrue(cards.element(boundBy: 1).hasFocus)
        }
        XCUIRemote.shared.press(.select)
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        focus(cards.firstMatch, in: app)
        XCUIRemote.shared.press(.left)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: follows)], timeout: 5), .completed)
        XCUIRemote.shared.press(.right)
        focus(users, in: app)
        XCUIRemote.shared.press(.down)
        focus(cards.firstMatch, in: app)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: users)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: follows)], timeout: 5), .completed)
    }

    @MainActor
    func testPlayerActionCardFocus() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusFirstVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        guard play.waitForExistence(timeout: 20) else { XCTFail("Detail missing"); return }
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCUIRemote.shared.press(.down)
        let actions = app.cells.containing(.staticText, identifier: "互动").firstMatch
        guard actions.waitForExistence(timeout: 10) else { XCTFail("Action tab missing"); return }
        focus(actions, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        for identifier in ["heart", "hand.thumbsup", "star"] {
            let card = app.buttons["player.action.\(identifier)"]
            guard card.waitForExistence(timeout: 5) else { XCTFail("Action card missing: \(identifier)"); return }
            focus(card, in: app)
            XCTAssertTrue(card.hasFocus)
            XCTAssertGreaterThan(card.frame.width, 0)
            XCTAssertGreaterThan(card.frame.height, 0)
        }
        // Do not change the authenticated account's follow/like/favorite state.
        let favorite = app.buttons["player.action.star"]
        if favorite.value as? String == "未选中" {
            for _ in 0..<2 {
                focus(favorite, in: app)
                XCUIRemote.shared.press(.select)
                XCTAssertTrue(app.staticTexts["收藏"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.buttons["取消"].firstMatch.exists)
                XCUIRemote.shared.press(.menu)
                XCTAssertTrue(favorite.waitForExistence(timeout: 10))
                XCTAssertTrue(favorite.hasFocus)
                XCTAssertEqual(favorite.value as? String, "未选中")
            }
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testCommentMemoryNavigation() {
        checkPlaybackNavigation(observationSeconds: 90)
    }

    @MainActor
    private func checkPlaybackNavigation(observationSeconds: UInt32) {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        print("DETAIL\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCTAssertEqual(app.state, .runningForeground)
        if observationSeconds > 0 {
            XCUIRemote.shared.press(.down)
            guard ensurePlaybackRemaining(Int(observationSeconds) * 4 + 120, in: app) else { return }
            print("MEMORY STAGE playback \(Date().timeIntervalSince1970)")
            sleep(observationSeconds)
        }
        XCUIRemote.shared.press(.down)
        sleep(2)
        XCUIRemote.shared.press(.down)
        sleep(1)
        print("PLAYBACK\n\(app.debugDescription)")
        let comments = app.cells.containing(.staticText, identifier: "评论").firstMatch
        guard comments.waitForExistence(timeout: 5) else {
            XCTFail("Comment tab missing")
            return
        }
        focus(comments, in: app)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        sleep(2)
        print("COMMENTS\n\(app.debugDescription)")
        let comment = app.buttons.matching(NSPredicate(format: "hasFocus == true AND value CONTAINS '点赞'")).firstMatch
        XCTAssertTrue(comment.exists)
        if observationSeconds > 0 {
            print("MEMORY STAGE comments \(Date().timeIntervalSince1970)")
            // AVKit hides the info panel when idle; keep the measured surface visible.
            for _ in 0..<(observationSeconds / 15) {
                sleep(15)
                XCUIRemote.shared.press(.down)
                XCUIRemote.shared.press(.up)
                guard comment.exists else {
                    print("COMMENT OBSERVATION FOCUS FAILURE\n\(app.debugDescription)")
                    let failureCapture = XCTAttachment(screenshot: app.screenshot())
                    failureCapture.name = "Comment observation focus failure"
                    failureCapture.lifetime = .keepAlways
                    add(failureCapture)
                    XCTFail("Comment panel lost focus during observation")
                    return
                }
            }
            XCTAssertEqual(app.state, .runningForeground)
        }
        XCUIRemote.shared.press(.select)
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        guard app.staticTexts["评论详情"].waitForExistence(timeout: 5) else {
            XCTFail("Comment detail did not open")
            return
        }
        print("COMMENT DETAIL\n\(app.debugDescription)")
        if observationSeconds > 0 {
            print("MEMORY STAGE detail \(Date().timeIntervalSince1970)")
            sleep(observationSeconds)
            XCTAssertEqual(app.state, .runningForeground)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
        if observationSeconds > 0 {
            print("MEMORY STAGE return \(Date().timeIntervalSince1970)")
            sleep(observationSeconds)
            XCTAssertEqual(app.state, .runningForeground)
            let origin = app.buttons["历史记录"]
            for _ in 0..<6 {
                if origin.exists { break }
                XCUIRemote.shared.press(.menu)
                if origin.waitForExistence(timeout: 3) { break }
            }
            guard origin.exists else {
                XCTFail("Playback did not return to the history page")
                return
            }
            print("MEMORY STAGE exit \(Date().timeIntervalSince1970)")
            sleep(30)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor
    private func feedCards(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.item.' OR identifier BEGINSWITH 'feed.history.'"))
    }

    @MainActor
    private func sidebarMenu(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let titles = ["推荐", "关注", "影视", "收藏", "历史", "搜索", "热门", "排行榜", "设置"]
        guard let index = titles.firstIndex(of: title) else {
            preconditionFailure("Unknown sidebar menu: \(title)")
        }
        return app.buttons["sidebar.menu.\(index)"]
    }

    @MainActor
    private func focusFirstVideo(in app: XCUIApplication) -> Bool {
        guard feedCards(in: app).firstMatch.waitForExistence(timeout: 20) else {
            XCTFail("Recommendation grid did not load")
            return false
        }
        XCUIRemote.shared.press(.down)
        let cell = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard cell.waitForExistence(timeout: 5) else {
            XCTFail("Down did not focus a video card")
            return false
        }
        return true
    }

    @MainActor
    func testImmersiveRecommendationNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        let web = app.buttons["网页端推荐"]
        XCTAssertTrue(web.waitForExistence(timeout: 20))
        focus(web, in: app)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        let tab = app.buttons["沉浸推荐"]
        XCTAssertTrue(tab.isSelected)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feedFlow.item.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25))
        XCTAssertTrue(tab.hasFocus, "Loading the first page must not steal the primary tab focus")
        XCUIRemote.shared.press(.down)
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        XCTAssertLessThan(rows.firstMatch.frame.minY, app.frame.minY + 180,
                          "Immersive list must not reserve an extra blank header")
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: tab)], timeout: 5), .completed)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        let beforeStep = focused.identifier
        XCUIRemote.shared.press(.right)
        let collapsed = app.buttons["feedFlow.collapsed"]
        XCTAssertTrue(collapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(collapsed.hasFocus)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(collapsed.hasFocus)
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        XCTAssertNotEqual(focused.identifier, beforeStep, "Collapsed preview down must select the next video")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(collapsed.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        XCTAssertEqual(focused.identifier, beforeStep, "Collapsed preview up must restore the previous video")
        var visited = Set<String>()
        for _ in 0..<15 {
            guard focused.exists else { XCTFail("Immersive list lost focus"); return }
            visited.insert(focused.identifier)
            if visited.count <= 5 { sleep(5) }
            XCTAssertGreaterThanOrEqual(focused.frame.minX, app.frame.minX + 40)
            XCTAssertLessThanOrEqual(focused.frame.maxX, app.frame.maxX - 40)
            XCUIRemote.shared.press(.down)
        }
        XCTAssertGreaterThan(visited.count, 12, "Browsing must continue beyond the initial target page")
        let selectedIdentity = focused.identifier
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(collapsed.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        let interaction = app.cells.containing(.staticText, identifier: "互动").firstMatch
        XCTAssertTrue(interaction.waitForExistence(timeout: 10), "Selection must enter the native player")
        for _ in 0..<4 {
            if rows.firstMatch.exists { break }
            XCUIRemote.shared.press(.menu)
            if rows.firstMatch.waitForExistence(timeout: 2) { break }
        }
        guard rows.firstMatch.waitForExistence(timeout: 5) else {
            XCTFail("Player did not return to immersive list\n\(app.debugDescription)")
            return
        }
        let returned = app.buttons[selectedIdentity]
        XCTAssertTrue(returned.hasFocus, "Player return must restore the selected content identity")
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: tab)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        let recommendation = sidebarMenu("推荐", in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: recommendation)], timeout: 5), .completed)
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
            // Native segmented focus animations update accessibility asynchronously.
            // Wait for arrival before issuing a correction in the opposite direction.
            let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: target)
            if XCTWaiter.wait(for: [arrived], timeout: 1) == .completed { return }
        }
        XCTFail("Remote focus did not reach \(target.label)")
    }

    @MainActor
    func testHotAndWeeklyNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let hotMenu = sidebarMenu("热门", in: app)
        XCTAssertTrue(hotMenu.waitForExistence(timeout: 10))
        focus(hotMenu, in: app)
        XCUIRemote.shared.press(.select)
        let hot = app.buttons["热门视频"]
        XCTAssertTrue(hot.waitForExistence(timeout: 10))
        focus(hot, in: app)
        guard focusFirstVideo(in: app) else { return }
        let hotCard = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertGreaterThanOrEqual(hotCard.frame.minX, app.frame.minX + 40)
        XCTAssertLessThanOrEqual(hotCard.frame.maxX, app.frame.maxX - 40)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 10))
        focus(hot, in: app)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        let weekly = app.buttons["每周必看"]
        XCTAssertTrue(weekly.isSelected)
        guard focusFirstVideo(in: app) else { return }
        let weeklyCard = feedCards(in: app).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertGreaterThanOrEqual(weeklyCard.frame.minX, app.frame.minX + 40)
        XCTAssertLessThanOrEqual(weeklyCard.frame.maxX, app.frame.maxX - 40)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail.action.play"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(feedCards(in: app).firstMatch.waitForExistence(timeout: 10))
        focus(weekly, in: app)
        XCTAssertTrue(weekly.hasFocus)
    }

    @MainActor
    func testSubscribedSecondaryTabs() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let cinema = sidebarMenu("影视", in: app)
        XCTAssertTrue(cinema.waitForExistence(timeout: 10))
        focus(cinema, in: app)
        XCUIRemote.shared.press(.select)
        let subscribed = app.buttons["已订阅"]
        XCTAssertTrue(subscribed.waitForExistence(timeout: 10))
        focus(subscribed, in: app)
        XCUIRemote.shared.press(.select)
        let all = app.buttons["全部"]
        XCTAssertTrue(all.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(all.hasFocus)
        XCTAssertGreaterThan(all.frame.minY, subscribed.frame.maxY)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        // Native segmented controls expose the confirmed segment through accessibility focus.
        let variety = app.buttons.matching(NSPredicate(format: "label == '综艺' AND hasFocus == true")).firstMatch
        XCTAssertTrue(variety.exists, app.debugDescription)
        XCTAssertTrue(variety.isSelected)
        XCTAssertGreaterThan(variety.frame.minY, subscribed.frame.maxY)
        XCTAssertFalse(all.isSelected)
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(subscribed.hasFocus)
    }

    @MainActor
    func testCinemaFilterFocusAndScrolling() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["网页端推荐"].hasFocus)
        XCUIRemote.shared.press(.left)
        print("FEED LEFT ROUTE\n\(app.debugDescription)")
        let cinema = sidebarMenu("影视", in: app)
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
    func testEnglishSettingsLocalization() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let settings = sidebarMenu("设置", in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        focus(settings, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["General"].exists)
        XCTAssertTrue(app.switches["Enable Casting"].exists)
        XCTAssertFalse(app.switches["启用投屏"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testLaunchAndSettingsNavigation() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let settings = sidebarMenu("设置", in: app)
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
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.option.' AND hasFocus == true")).firstMatch.exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["settings.cancel"].exists)
        XCTAssertTrue(quality.hasFocus, "Cancelling a setting choice must restore its row")
        for _ in 0..<15 { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(firstSwitch.exists)
        XCTAssertEqual(heading.frame, headingFrame)
        XCTAssertGreaterThanOrEqual(app.scrollViews.firstMatch.frame.minY, heading.frame.maxY + 24)
        XCTAssertTrue(app.staticTexts["设置"].firstMatch.exists)
        XCUIRemote.shared.press(.left)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: settings)], timeout: 5), .completed)
        XCTAssertTrue(settings.hasFocus, "Left from settings must focus the sidebar")
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: settings)], timeout: 5), .completed)
        XCTAssertTrue(settings.hasFocus, "Menu from settings must focus the sidebar")
    }

    @MainActor
    func testSpeedNotification() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        func openSpeed() -> XCUIElement {
            XCUIRemote.shared.press(.left)
            let settings = sidebarMenu("设置", in: app)
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            focus(settings, in: app)
            XCUIRemote.shared.press(.select)
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '默认播放速度'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            focus(row, in: app)
            XCUIRemote.shared.press(.select)
            return row
        }
        _ = openSpeed()
        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.option.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        let originalLabel = original.label
        defer {
            app.terminate()
            app.launch()
            _ = openSpeed()
            let restore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.option.' AND label == %@", originalLabel)).firstMatch
            XCTAssertTrue(restore.waitForExistence(timeout: 5))
            focus(restore, in: app)
            XCUIRemote.shared.press(.select)
        }
        let faster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.option.' AND label == '1.5X'")).firstMatch
        XCTAssertTrue(faster.waitForExistence(timeout: 5))
        focus(faster, in: app)
        XCUIRemote.shared.press(.select)
        let speedRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '默认播放速度' AND label CONTAINS '1.5X'")).firstMatch
        XCTAssertTrue(speedRow.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail.action.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        focus(play, in: app)
        XCUIRemote.shared.press(.select)
        let notification = app.staticTexts["player.speedNotification"]
        XCTAssertTrue(notification.waitForExistence(timeout: 20))
        XCTAssertFalse(notification.hasFocus)
        XCTAssertTrue(notification.label.contains("1.5X"))
        sleep(4)
        XCTAssertFalse(notification.exists)
    }

    @MainActor
    func testSettingsInputCancel() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.left)
        let settings = sidebarMenu("设置", in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        focus(settings, in: app)
        XCUIRemote.shared.press(.select)
        let server = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '设置港澳台解析服务器'")).firstMatch
        for _ in 0..<45 {
            if server.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        focus(server, in: app)
        let before = server.label
        XCUIRemote.shared.press(.select)
        let input = app.textFields["settings.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings.confirm"].exists)
        focus(input, in: app)
        XCUIRemote.shared.press(.select)
        input.typeText("cancel-check.invalid")
        XCTAssertTrue(String(describing: input.value ?? "").contains("cancel-check.invalid"))
        XCUIRemote.shared.press(.menu)
        let cancel = app.buttons["settings.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        focus(cancel, in: app)
        XCTAssertTrue(cancel.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(app.textFields["settings.input"].exists)
        XCTAssertEqual(server.label, before, "Cancelling input must not change the stored server")
        XCTAssertTrue(server.hasFocus)
    }
}
