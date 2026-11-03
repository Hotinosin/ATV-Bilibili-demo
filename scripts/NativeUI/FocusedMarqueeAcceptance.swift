import XCTest
import UIKit

final class FocusedMarqueeAcceptance: XCTestCase {
    @MainActor
    func testExploreTVSettingsAccessibilityReadOnly() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.TVSettings")
        settings.launch()
        defer { settings.terminate() }
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
        print("TV SETTINGS READONLY AX\n\(settings.debugDescription)")
        let attachment = XCTAttachment(screenshot: settings.screenshot())
        attachment.name = "TV Settings readonly initial screen"
        attachment.lifetime = .keepAlways
        add(attachment)
        let accessibility = settings.cells.matching(NSPredicate(format: "label == '无障碍'")).firstMatch
        guard accessibility.waitForExistence(timeout: 5) else {
            XCTFail("Confirmed Settings accessibility entry missing"); return
        }
        for _ in 0..<12 {
            if accessibility.hasFocus { break }
            XCUIRemote.shared.press(.down)
        }
        guard accessibility.hasFocus else {
            XCTFail("Unable to focus accessibility entry without changing settings\n\(settings.debugDescription)")
            return
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(settings.navigationBars["无障碍"].waitForExistence(timeout: 10))
        print("TV SETTINGS ACCESSIBILITY READONLY AX\n\(settings.debugDescription)")
        let accessibilityCapture = XCTAttachment(screenshot: settings.screenshot())
        accessibilityCapture.name = "TV Settings readonly accessibility screen"
        accessibilityCapture.lifetime = .keepAlways
        add(accessibilityCapture)
        let motion = settings.cells.matching(NSPredicate(format: "label == '动态效果'")).firstMatch
        guard motion.waitForExistence(timeout: 5) else {
            XCTFail("Confirmed motion page entry missing"); return
        }
        for _ in 0..<12 {
            if motion.hasFocus { break }
            let current = settings.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard current.exists else { XCTFail("Settings cell focus missing"); return }
            XCUIRemote.shared.press(current.frame.midY < motion.frame.midY ? .down : .up)
        }
        guard motion.hasFocus else {
            XCTFail("Unable to focus motion page entry\n\(settings.debugDescription)"); return
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(settings.navigationBars["动态效果"].waitForExistence(timeout: 10))
        print("TV SETTINGS MOTION READONLY AX\n\(settings.debugDescription)")
        let motionCapture = XCTAttachment(screenshot: settings.screenshot())
        motionCapture.name = "TV Settings readonly motion screen"
        motionCapture.lifetime = .keepAlways
        add(motionCapture)
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let rgba: [UInt8]
    }

    @MainActor
    private func focusSettingsCell(_ cell: XCUIElement, in settings: XCUIApplication) -> Bool {
        guard cell.waitForExistence(timeout: 5) else {
            XCTFail("Settings row missing\n\(settings.debugDescription)"); return false
        }
        for _ in 0..<12 {
            if cell.hasFocus { return true }
            let current = settings.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard current.exists else { XCTFail("Settings focus missing"); return false }
            XCUIRemote.shared.press(current.frame.midY < cell.frame.midY ? .down : .up)
        }
        XCTFail("Settings row did not gain focus\n\(settings.debugDescription)")
        return false
    }

    @MainActor
    private func openReduceMotionRow(in settings: XCUIApplication) -> XCUIElement? {
        settings.activate()
        guard settings.wait(for: .runningForeground, timeout: 10) else {
            XCTFail("Settings activation failed"); return nil
        }
        let row = settings.cells.matching(NSPredicate(format: "label == '减弱动态效果'")).firstMatch
        if !row.exists {
            for _ in 0..<4 {
                if settings.navigationBars["设置"].exists { break }
                XCUIRemote.shared.press(.menu)
            }
            guard settings.navigationBars["设置"].waitForExistence(timeout: 5) else {
                XCTFail("Unable to return Settings to its root"); return nil
            }
            for title in ["无障碍", "动态效果"] {
                let entry = settings.cells.matching(NSPredicate(format: "label == %@", title)).firstMatch
                guard focusSettingsCell(entry, in: settings) else { return nil }
                XCUIRemote.shared.press(.select)
                guard settings.navigationBars[title].waitForExistence(timeout: 10) else {
                    XCTFail("Settings navigation failed: \(title)"); return nil
                }
            }
        }
        guard focusSettingsCell(row, in: settings) else { return nil }
        return row
    }

    @MainActor
    private func setReduceMotionRow(_ row: XCUIElement, to value: String) -> Bool {
        guard row.hasFocus, let current = row.value as? String, ["打开", "关闭"].contains(current) else {
            XCTFail("Reduce Motion row focus/value invalid"); return false
        }
        if current != value { XCUIRemote.shared.press(.select) }
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: row)
        guard XCTWaiter.wait(for: [expectation], timeout: 5) == .completed else {
            XCTFail("Reduce Motion did not reach \(value)"); return false
        }
        return true
    }

    @MainActor
    private func capture(_ element: XCUIElement, in app: XCUIApplication, name: String) -> Pixels? {
        let screenshot = app.screenshot().image
        guard let pixels = screenshot.cgImage else { XCTFail("Missing screenshot pixels"); return nil }
        let frame = element.frame
        guard abs(frame.width - 900) < 1, abs(frame.height - 60) < 1 else {
            XCTFail("Invalid fixed viewport: \(frame)\n\(app.debugDescription)"); return nil
        }
        let scaleX = CGFloat(pixels.width) / app.frame.width
        let scaleY = CGFloat(pixels.height) / app.frame.height
        // Exclude the 60pt edge fades and any button edge. Only compare glyphs.
        let rect = frame.insetBy(dx: 70, dy: 12)
            .offsetBy(dx: -app.frame.minX, dy: -app.frame.minY)
            .applying(CGAffineTransform(scaleX: scaleX, y: scaleY)).integral
        print("MARQUEE CROP \(name): viewport=\(frame), pixels=\(pixels.width)x\(pixels.height), crop=\(rect)")
        guard let cropped = pixels.cropping(to: rect) else {
            XCTFail("Missing local text crop: \(name)"); return nil
        }
        let width = cropped.width
        let height = cropped.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                            CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { XCTFail("Unable to decode crop"); return nil }
        let glyphPixels = stride(from: 0, to: rgba.count, by: 4).filter { rgba[$0] > 100 }.count
        XCTAssertGreaterThan(glyphPixels, 50, "Blank text must not pass stability checks")
        let attachment = XCTAttachment(image: UIImage(cgImage: cropped))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return Pixels(width: width, height: height, rgba: rgba)
    }

    private func changedFraction(_ first: Pixels, _ second: Pixels) -> Double {
        guard first.width == second.width, first.height == second.height else {
            XCTFail("Text crop geometry changed"); return 1
        }
        let changed = stride(from: 0, to: first.rgba.count, by: 4).filter { index in
            (0..<3).contains { abs(Int(first.rgba[index + $0]) - Int(second.rgba[index + $0])) > 40 }
        }.count
        return Double(changed) / Double(first.width * first.height)
    }

    @MainActor
    private func expectFocus(_ element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }

    @MainActor
    func testFocusedMarqueeLocalMotionAndReset() throws {
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("Normal-motion acceptance NOT completed: the dedicated simulator must have Reduce Motion disabled.")
        }
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.MarqueeProbe")
        app.launch()
        defer { app.terminate() }
        let long = app.buttons["marquee.probe.long"]
        let short = app.buttons["marquee.probe.short"]
        let longViewport = app.descendants(matching: .any)["marquee.probe.longViewport"].firstMatch
        let shortViewport = app.descendants(matching: .any)["marquee.probe.shortViewport"].firstMatch
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["marquee.probe.reduceMotion"].label, "reduce-motion:off")
        expectFocus(short)
        guard let home = capture(longViewport, in: app, name: "long-unfocused-home"),
              let shortBefore = capture(shortViewport, in: app, name: "short-focused-before") else { return }
        Thread.sleep(forTimeInterval: 2.3)
        guard let shortAfter = capture(shortViewport, in: app, name: "short-focused-after") else { return }
        XCTAssertLessThan(changedFraction(shortBefore, shortAfter), 0.002, "Short focused text must not scroll")
        XCUIRemote.shared.press(.up)
        expectFocus(long)
        Thread.sleep(forTimeInterval: 1.5)
        guard let moving = capture(longViewport, in: app, name: "long-moving") else { return }
        XCTAssertGreaterThan(changedFraction(home, moving), 0.015, "Long text glyphs must actually move")
        XCUIRemote.shared.press(.down)
        expectFocus(short)
        Thread.sleep(forTimeInterval: 0.3)
        guard let reset = capture(longViewport, in: app, name: "long-focus-loss-reset") else { return }
        XCTAssertLessThan(changedFraction(home, reset), 0.002, "Focus loss must restore home text")
        Thread.sleep(forTimeInterval: 2)
        guard let idle = capture(longViewport, in: app, name: "long-focus-loss-idle") else { return }
        XCTAssertLessThan(changedFraction(reset, idle), 0.002, "Unfocused text must remain stationary")
    }

    @MainActor
    func testFocusedMarqueeReducedMotionIsStationary() throws {
        // Settings and probe run on the explicit dedicated destination chosen by the runner.
        let settings = XCUIApplication(bundleIdentifier: "com.apple.TVSettings")
        settings.launch()
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.MarqueeProbe")
        guard let row = openReduceMotionRow(in: settings),
              let original = row.value as? String, ["打开", "关闭"].contains(original) else {
            XCTFail("Cannot safely record original Reduce Motion value")
            settings.terminate()
            return
        }
        let preview = settings.cells.matching(NSPredicate(format: "label == '自动播放视频预览'")).firstMatch
        guard let originalPreview = preview.value as? String, ["打开", "关闭"].contains(originalPreview) else {
            XCTFail("Cannot record video preview value before changing Reduce Motion")
            settings.terminate()
            return
        }
        // Register restoration before the first mutation, including failures and early returns.
        defer {
            app.terminate()
            if let restoredRow = openReduceMotionRow(in: settings) {
                if !setReduceMotionRow(restoredRow, to: original) {
                    XCTFail("RESTORE FAILED: Reduce Motion original value \(original)")
                }
                XCTAssertEqual(restoredRow.value as? String, original, "Original Reduce Motion setting must be restored")
                XCTAssertEqual(preview.value as? String, originalPreview, "Video preview setting must remain untouched")
                print("REDUCE MOTION RESTORE CHECK: expected=\(original), actual=\(restoredRow.value ?? "missing")")
            } else {
                XCTFail("RESTORE FAILED: could not navigate to Reduce Motion")
            }
            settings.terminate()
        }
        guard setReduceMotionRow(row, to: "打开") else { return }
        app.launch()
        let long = app.buttons["marquee.probe.long"]
        let longViewport = app.descendants(matching: .any)["marquee.probe.longViewport"].firstMatch
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        let realEnvironment = app.staticTexts["marquee.probe.reduceMotion"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'reduce-motion:on'"), object: realEnvironment)
        guard XCTWaiter.wait(for: [enabled], timeout: 10) == .completed else {
            XCTFail("Production SwiftUI environment did not observe real Reduce Motion enabled"); return
        }
        expectFocus(app.buttons["marquee.probe.short"])
        guard let home = capture(longViewport, in: app, name: "reduced-motion-home") else { return }
        XCUIRemote.shared.press(.up)
        expectFocus(long)
        Thread.sleep(forTimeInterval: 1.5)
        guard let first = capture(longViewport, in: app, name: "reduced-motion-after-wait") else { return }
        XCTAssertLessThan(changedFraction(home, first), 0.002)
        Thread.sleep(forTimeInterval: 2)
        guard let second = capture(longViewport, in: app, name: "reduced-motion-still-focused") else { return }
        XCTAssertLessThan(changedFraction(first, second), 0.002, "Reduced motion must prevent glyph movement")
    }
}
