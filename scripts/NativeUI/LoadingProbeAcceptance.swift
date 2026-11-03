import XCTest
import UIKit

final class LoadingProbeAcceptance: XCTestCase {
    @MainActor private func read(_ app: XCUIApplication) -> [String: Any] {
        let value = app.staticTexts["loading.probe.diagnostics"].value as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any] ?? [:]
    }
    @MainActor private func wait(_ app: XCUIApplication, _ condition: @escaping ([String: Any]) -> Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition(self.read(app)) }, object: nil)
        let result = XCTWaiter.wait(for: [expectation], timeout: 15) == .completed
        XCTAssertTrue(result, "Loading fixture condition failed: \(read(app))")
        return result
    }
    @MainActor private func select(_ id: String, _ app: XCUIApplication) -> Bool {
        let button = app.buttons["loading.probe." + id]
        guard button.waitForExistence(timeout: 10) else { XCTFail("Control missing"); return false }
        for _ in 0..<12 {
            if button.hasFocus { XCUIRemote.shared.press(.select); return true }
            let current = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard current.exists else { XCTFail("Control focus missing"); return false }
            XCUIRemote.shared.press(current.frame.midX < button.frame.midX ? .right : .left)
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: button)
            _ = XCTWaiter.wait(for: [focused], timeout: 1)
        }
        XCTFail("Control did not focus")
        return false
    }
    // Sample most of the actual overlay, excluding fixture controls and edges.
    @MainActor private func colors(_ app: XCUIApplication) -> (red: Double, green: Double) {
        guard let image = app.screenshot().image.cgImage else { XCTFail("Screenshot missing"); return (0, 0) }
        let scale = CGFloat(image.width) / app.frame.width
        let rect = CGRect(x: 180, y: 140, width: 1480, height: 500).applying(CGAffineTransform(scaleX: scale, y: scale))
        guard let crop = image.cropping(to: rect) else { XCTFail("Overlay crop missing"); return (0, 0) }
        var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: crop.width, height: crop.height,
                bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            return true
        }
        XCTAssertTrue(ok)
        var red = 0, green = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = Int(bytes[i]), g = Int(bytes[i + 1]), b = Int(bytes[i + 2])
            if r > 20 && r > g + 8 && r > b + 8 { red += 1 }
            if g > 20 && g > r + 8 && g > b + 8 { green += 1 }
        }
        let count = Double(crop.width * crop.height)
        return (Double(red) / count, Double(green) / count)
    }
    @MainActor func testReplacementRejectsOldImageAndReleasesHosts() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.LoadingProbe")
        app.launch()
        defer { app.terminate() }
        guard wait(app, { $0["ready"] as? Bool == true }),
              select("red", app),
              wait(app, { ($0["redRequests"] as? Int ?? 0) > 0 && $0["loaded"] as? Bool == false }),
              select("green", app),
              wait(app, { ($0["greenRequests"] as? Int ?? 0) > 0 }),
              select("releaseGreen", app),
              wait(app, { $0["loaded"] as? Bool == true && $0["containment"] as? Bool == true }),
              select("releaseRed", app) else { return }
        Thread.sleep(forTimeInterval: 2)
        XCTAssertGreaterThan(colors(app).green, 0.5)
        XCTAssertEqual(colors(app).red, 0)
        guard wait(app, { $0["retiredAlive"] as? Int == 0 && $0["detached"] as? Bool == true }) else { return }
        for _ in 0..<3 {
            let previousRequests = read(app)["greenRequests"] as? Int ?? 0
            guard select("green", app),
                  wait(app, { $0["loaded"] as? Bool == true && $0["retiredAlive"] as? Int == 0 &&
                      ($0["greenRequests"] as? Int ?? 0) > previousRequests &&
                      $0["containment"] as? Bool == true }) else { return }
        }
        XCTAssertGreaterThan(colors(app).green, 0.5, "Blank or small residual images cannot pass")
    }
    @MainActor func testExitDuringPendingImageReleasesAVKitAndLoading() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.LoadingProbe")
        app.launch()
        defer { app.terminate() }
        guard wait(app, { $0["ready"] as? Bool == true }),
              select("red", app),
              wait(app, { ($0["redRequests"] as? Int ?? 0) > 0 && $0["loaded"] as? Bool == false &&
                  $0["containment"] as? Bool == true }),
              select("exit", app),
              wait(app, { $0["stageReleased"] as? Bool == true && $0["playerReleased"] as? Bool == true &&
                  $0["retiredAlive"] as? Int == 0 && $0["active"] as? Bool == false }),
              select("releaseRed", app) else { return }
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(read(app)["active"] as? Bool, false)
        XCTAssertEqual(colors(app).red, 0)
        guard select("green", app), select("releaseGreen", app),
              wait(app, { $0["loaded"] as? Bool == true && $0["containment"] as? Bool == true }) else { return }
        XCTAssertGreaterThan(colors(app).green, 0.5, "New real host must still render after exit")
    }
}
