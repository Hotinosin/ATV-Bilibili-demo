import XCTest
import UIKit
import Darwin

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
        try checkLivePlayback(observationSeconds: 0)
    }

    @MainActor
    func testLivePlaybackSoak() throws {
        try checkLivePlayback(observationSeconds: 600)
    }

    @MainActor
    private func checkLivePlayback(observationSeconds: UInt32) throws {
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
        guard focusFirstVideo(in: app) else { return }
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
            XCUIRemote.shared.press(.select)
            let play = app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch
            guard play.waitForExistence(timeout: 20) else {
                XCTFail("Playback action missing in cycle \(cycle)")
                return
            }
            XCUIRemote.shared.press(.select)
            sleep(8)
            do { try seekFixtureToStart() } catch {
                XCTFail("Unable to reset cycle \(cycle): \(error)")
                return
            }
            XCUIRemote.shared.press(.down)
            sleep(2)
            let elapsed = app.otherElements["AXElapsedTime"]
            guard elapsed.exists else { XCTFail("Playback time missing"); return }
            func seconds(_ value: String) -> Int {
                value.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            }
            let start = seconds(elapsed.label)
            guard start <= 15 else { XCTFail("Cycle did not reset to start"); return }
            print("CYCLE STAGE play\(cycle) \(Date().timeIntervalSince1970)")
            sleep(45)
            XCTAssertEqual(app.state, .runningForeground)
            XCUIRemote.shared.press(.down)
            guard elapsed.waitForExistence(timeout: 5) else { XCTFail("Playback time disappeared"); return }
            XCTAssertGreaterThanOrEqual(seconds(elapsed.label) - start, 40)
            let origin = app.buttons["历史记录"]
            for _ in 0..<6 {
                if origin.exists { break }
                XCUIRemote.shared.press(.menu)
                if origin.waitForExistence(timeout: 3) { break }
            }
            guard origin.exists else { XCTFail("Cycle did not return to history"); return }
            print("CYCLE STAGE idle\(cycle) \(Date().timeIntervalSince1970)")
            sleep(30)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor
    func testPlaybackSoak() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard focusLongVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        sleep(10)
        checkPlaybackSoak(in: app)
    }

    @MainActor
    private func focusLongVideo(in app: XCUIApplication) -> Bool {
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
        guard longVideo.exists else { XCTFail("Long video fixture missing"); return false }
        focus(longVideo, in: app)
        return longVideo.hasFocus
    }

    @MainActor
    private func checkPlaybackSoak(in app: XCUIApplication) {
        do { try seekFixtureToStart() } catch {
            XCTFail("Unable to reset fixed fixture: \(error)")
            return
        }
        sleep(2)
        XCUIRemote.shared.press(.down)
        sleep(1)
        let start = app.otherElements["AXElapsedTime"].label
        let startSeconds = start.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        guard startSeconds <= 15 else {
            XCTFail("Fixed fixture did not seek to the same starting point: \(start)")
            return
        }
        let remaining = app.otherElements["AXRemainingTime"].label
        let remainingSeconds = remaining.replacingOccurrences(of: "-", with: "")
            .split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        guard remainingSeconds >= 650 else {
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
        for _ in 0..<6 {
            if app.buttons["网页端推荐"].exists { break }
            XCUIRemote.shared.press(.menu)
            sleep(1)
        }
        print("SOAK EXIT")
        sleep(30)
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func seekFixtureToStart() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9958).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw POSIXError(.ECONNREFUSED) }
        func write(_ data: Data) throws {
            try data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.send(fd, bytes.baseAddress! + offset, bytes.count - offset, 0)
                    guard count > 0 else { throw POSIXError(.EIO) }
                    offset += count
                }
            }
        }
        try write(Data("SETUP /projection HTTP/1.1\r\nSession: memory-fixture\r\n\r\n".utf8))
        var header = Data()
        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
            var byte: UInt8 = 0
            guard header.count < 65_536, recv(fd, &byte, 1, 0) == 1 else { throw POSIXError(.EIO) }
            header.append(byte)
        }
        guard String(decoding: header, as: UTF8.self).hasPrefix("NVA 200 OK") else { throw POSIXError(.EPROTO) }
        let body = Array("{\"seekTs\":0}".utf8)
        var packet: [UInt8] = [0xe0, 3, 0, 0, 0, 1, 1, 3, 100, 109, 67, 4, 83, 101, 101, 107, 0, 0, 0, UInt8(body.count)]
        packet.append(contentsOf: body)
        try write(Data(packet))
        // Keep the session active until the main-actor command is delivered.
        sleep(1)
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
        checkPlaybackNavigation(observationSeconds: 0)
    }

    @MainActor
    func testCommentMemoryNavigation() {
        checkPlaybackNavigation(observationSeconds: 90)
    }

    @MainActor
    private func checkPlaybackNavigation(observationSeconds: UInt32) {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili")
        app.launch()
        XCTAssertTrue(app.buttons["网页端推荐"].waitForExistence(timeout: 20))
        guard observationSeconds > 0 ? focusLongVideo(in: app) : focusFirstVideo(in: app) else { return }
        XCUIRemote.shared.press(.select)
        let play = app.staticTexts.matching(NSPredicate(format: "label == '播放' OR label == '继续播放'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        print("DETAIL\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        sleep(8)
        XCTAssertEqual(app.state, .runningForeground)
        if observationSeconds > 0 {
            do { try seekFixtureToStart() } catch {
                XCTFail("Unable to reset comment fixture: \(error)")
                return
            }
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
