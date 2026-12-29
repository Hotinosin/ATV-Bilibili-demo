// ## [2026-12-30]
// - Format the stream metadata shared by live and on-demand menus.

import Foundation

enum StreamMenuLabels {
    static func frameRate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let first = Double(parts[0]) else { return nil }
        let denominator = parts.count == 2 ? Double(parts[1]) : 1
        guard let denominator, denominator > 0 else { return nil }
        let fps = (first / denominator).rounded()
        guard fps.isFinite, (1...1000).contains(fps) else { return nil }
        return "\(Int(fps))fps"
    }

    static func dynamicRange(dolby: Bool, hdr: Bool) -> String? {
        dolby ? "杜比视界" : (hdr ? "HDR" : nil)
    }
}
