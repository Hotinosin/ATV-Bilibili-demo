import XCTest
import UIKit

final class CommentAcceptance: XCTestCase {
    private struct Snapshot {
        let fields: [String: Any]
        var text: String { fields["text"] as? String ?? "" }
        var id: String { fields["id"] as? String ?? "" }
        func number(_ key: String) -> Double { (fields[key] as? NSNumber)?.doubleValue ?? -1 }
        var frame: CGRect { CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height")) }
    }

    @MainActor
    private func snapshot(in app: XCUIApplication) -> Snapshot? {
        guard let value = app.staticTexts["comment.probe.diagnostics"].value as? String,
              let data = value.data(using: .utf8),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              fields["id"] != nil else { return nil }
        return Snapshot(fields: fields)
    }

    @MainActor
    private func waitSnapshot(in app: XCUIApplication, matching condition: (Snapshot) -> Bool) -> Snapshot? {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let value = snapshot(in: app), condition(value) { return value }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("Production comment condition timed out\n\(app.debugDescription)")
        return nil
    }

    @MainActor
    private func select(_ id: String, in app: XCUIApplication) -> Bool {
        let target = app.buttons["comment.probe.\(id)"]
        guard target.waitForExistence(timeout: 10) else { XCTFail("Fixture control missing: \(id)"); return false }
        for _ in 0..<12 {
            if target.hasFocus { XCUIRemote.shared.press(.select); return true }
            let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard focused.exists else { XCTFail("Fixture control focus missing"); return false }
            XCUIRemote.shared.press(focused.frame.midX < target.frame.midX ? .right : .left)
        }
        XCTFail("Cannot focus fixture control: \(id)")
        return false
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
        func count(_ color: String, rows: Range<Int>? = nil) -> Int {
            let rows = rows ?? 0..<height
            return rows.reduce(0) { total, y in
                total + (0..<width).filter { x in
                    let index = (y * width + x) * 4
                    let r = Int(bytes[index]), g = Int(bytes[index + 1]), b = Int(bytes[index + 2])
                    if color == "red" { return r > 180 && r - g > 80 && r - b > 80 }
                    if color == "green" { return g > 180 && g - r > 80 && g - b > 80 }
                    return min(r, g, b) > 180
                }.count
            }
        }
    }

    @MainActor
    private func capture(_ snapshot: Snapshot, in app: XCUIApplication, name: String) -> Pixels? {
        XCTAssertGreaterThan(snapshot.number("width"), 0)
        XCTAssertGreaterThanOrEqual(snapshot.number("height"), snapshot.number("requiredHeight") - 1,
                                    "Production full text must fit its measured attributed content")
        XCTAssertTrue(app.frame.contains(snapshot.frame), "Whole production body must be visible in this fixture")
        guard let image = app.screenshot().image.cgImage else { XCTFail("Screenshot missing"); return nil }
        let rect = snapshot.frame.offsetBy(dx: -app.frame.minX, dy: -app.frame.minY)
            .applying(CGAffineTransform(scaleX: CGFloat(image.width) / app.frame.width,
                                       y: CGFloat(image.height) / app.frame.height)).integral
        guard let crop = image.cropping(to: rect) else { XCTFail("Production body crop missing"); return nil }
        var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let decoded = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: crop.width, height: crop.height,
                                          bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            return true
        }
        guard decoded else { XCTFail("Crop decode failed"); return nil }
        let attachment = XCTAttachment(image: UIImage(cgImage: crop))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let pixels = Pixels(width: crop.width, height: crop.height, bytes: bytes)
        XCTAssertGreaterThan(pixels.count("white"), 50, "Blank text cannot pass")
        return pixels
    }

    @MainActor
    func testProductionCommentFullTextAndEmojiArrival() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.CommentProbe")
        app.launch()
        defer { app.terminate() }
        guard let pending = waitSnapshot(in: app, matching: { $0.number("redRequests") > 0 && $0.number("loaded") == 0 }) else { return }
        XCTAssertEqual(pending.number("attachments"), 2)
        XCTAssertTrue(pending.text.contains("LONG START") && pending.text.contains("LONG END"))
        XCTAssertEqual(pending.number("compactLines"), 1)
        XCTAssertLessThanOrEqual(pending.number("compactHeight"), 80)
        guard let before = capture(pending, in: app, name: "long-text-before-download") else { return }
        XCTAssertEqual(before.count("red"), 0)
        guard select("releaseRed", in: app),
              let loaded = waitSnapshot(in: app, matching: { $0.number("loaded") == 2 }) else { return }
        XCTAssertEqual(loaded.id, pending.id)
        XCTAssertEqual(loaded.frame.height, pending.frame.height, accuracy: 1, "Reserved attachment geometry must avoid layout jumps")
        guard let after = capture(loaded, in: app, name: "long-text-first-and-last-emoji-visible") else { return }
        let band = min(after.height / 3, max(1, Int(Double(after.height) * 55 / loaded.frame.height)))
        XCTAssertGreaterThan(after.count("red", rows: 0..<band), 100, "First production attachment must visibly arrive")
        XCTAssertGreaterThan(after.count("red", rows: (after.height - band)..<after.height), 100,
                             "Last attachment proves the bottom of the long body is rendered")
        XCTAssertGreaterThan(after.count("white", rows: (after.height - band)..<after.height), 50,
                             "Final text line must not be clipped")
    }

    @MainActor
    func testProductionCommentReuseRejectsLateEmoji() {
        let app = XCUIApplication(bundleIdentifier: "com.popsand.Bili.CommentProbe")
        app.launch()
        defer { app.terminate() }
        guard let original = waitSnapshot(in: app, matching: { $0.number("redRequests") > 0 && $0.number("loaded") == 0 }),
              select("showB", in: app),
              let pendingB = waitSnapshot(in: app, matching: { $0.text.hasPrefix("SHORT B") && $0.number("greenRequests") > 0 && $0.number("loaded") == 0 }) else { return }
        XCTAssertEqual(pendingB.id, original.id, "The actual UILabel must be reused, not rebuilt")
        XCTAssertFalse(pendingB.text.contains("LONG"))
        XCTAssertTrue(pendingB.text.hasSuffix("B END"))
        XCTAssertLessThan(pendingB.frame.height, original.frame.height)
        guard select("releaseGreen", in: app),
              let loadedB = waitSnapshot(in: app, matching: { $0.text.hasPrefix("SHORT B") && $0.number("loaded") == 1 }),
              select("releaseRed", in: app) else { return }
        XCTAssertEqual(loadedB.id, original.id)
        guard waitSnapshot(in: app, matching: { $0.number("redReleases") > 0 }) != nil else { return }
        Thread.sleep(forTimeInterval: 2)
        guard let late = snapshot(in: app), let pixels = capture(late, in: app, name: "reused-body-after-old-response-release") else { return }
        XCTAssertEqual(late.id, original.id)
        XCTAssertEqual(late.text, loadedB.text)
        XCTAssertEqual(late.frame.height, loadedB.frame.height, accuracy: 1)
        XCTAssertGreaterThan(pixels.count("green"), 100)
        XCTAssertEqual(pixels.count("red"), 0, "Cancelled old red attachment must not appear in B")
        guard select("showA", in: app),
              let returned = waitSnapshot(in: app, matching: { $0.text.hasPrefix("LONG START") && $0.number("loaded") == 2 }) else { return }
        XCTAssertEqual(returned.id, original.id)
        XCTAssertEqual(returned.frame.height, original.frame.height, accuracy: 1)
        guard let restored = capture(returned, in: app, name: "long-body-restored") else { return }
        XCTAssertGreaterThan(restored.count("red"), 200)
        XCTAssertEqual(restored.count("green"), 0)
    }
}
