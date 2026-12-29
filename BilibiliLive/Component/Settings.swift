//
//  Settings.swift
//  BilibiliLive
//
//  Created by whw on 2022/10/19.
//

import Combine
import Foundation
import SwiftUI
import Synchronization

enum AudioPreference: String, Codable, CaseIterable, Sendable {
    case hiRes
    case dolby

    var title: String { self == .hiRes ? "Hi-Res 无损" : "杜比全景声" }

    static func toggle(_ preference: Self, in order: inout [Self]) {
        if order.contains(preference) {
            order.removeAll { $0 == preference }
        } else {
            order.append(preference)
        }
    }

    static func rank(_ format: String, order: [Self]) -> Int {
        let format = format.lowercased()
        let preference: Self? = format.contains("flac") ? .hiRes :
            (format.contains("ec-3") || format.contains("ac-3") || format.contains("dolby") ? .dolby : nil)
        guard let preference else { return order.count }
        return order.firstIndex(of: preference) ?? order.count + 1
    }

    static func migratedOrder(legacyEnabled: Bool) -> [Self] {
        legacyEnabled ? [.dolby, .hiRes] : []
    }
}

enum FeedDisplayStyle: Codable, CaseIterable, Sendable {
    case big
    case large
    case normal
    case sideBar

    var hideInSetting: Bool {
        self == .sideBar
    }
}

@MainActor
class Defaults {
    static let shared = Defaults()
    private init() {}

    @Published(key: "Settings.danmuStatus") var showDanmu = true
}

enum Settings {
    // ponytail: one lock for settings; split only if measured contention warrants it.
    private static let storage = Mutex(Storage())

    private struct Storage {
        @UserDefaultCodable("Settings.displayStyle", defaultValue: .normal)
        var displayStyle: FeedDisplayStyle

        @UserDefault("Settings.direatlyEnterVideo", defaultValue: false)
        var direatlyEnterVideo: Bool

        @UserDefaultCodable("Settings.mediaQuality", defaultValue: .quality_1080p)
        var mediaQuality: MediaQualityEnum

        @UserDefaultCodable("Settings.mediaPlayerSpeed", defaultValue: PlaySpeed.default)
        var mediaPlayerSpeed: PlaySpeed

        @UserDefaultCodable("Settings.danmuArea", defaultValue: .style_75)
        var danmuArea: DanmuArea

        @UserDefaultCodable("Settings.danmuSize", defaultValue: .size_36)
        var danmuSize: DanmuSize

        @UserDefaultCodable("Settings.danmuAILevel", defaultValue: 1)
        var danmuAILevel: Int32

        @UserDefaultCodable("Settings.danmuDuration", defaultValue: 8)
        var danmuDuration: Double

        @UserDefault("Settings.losslessAudio", defaultValue: false)
        var losslessAudio: Bool

        @UserDefaultCodable("Settings.audioPreferences", defaultValue: [AudioPreference]())
        var audioPreferences: [AudioPreference]

        @UserDefault("Settings.preferAvc", defaultValue: false)
        var preferAvc: Bool

        @UserDefaultCodable("Settings.videoCodecPreference", defaultValue: VideoCodecPreference.automatic)
        var videoCodecPreference: VideoCodecPreference

        @UserDefault("Settings.disableAV1", defaultValue: false)
        var disableAV1: Bool

        @UserDefault("Settings.multiCDNEnabled", defaultValue: false)
        var multiCDNEnabled: Bool

        @UserDefault("Settings.danmuMask", defaultValue: true)
        var danmuMask: Bool

        @UserDefault("Settings.vnMask", defaultValue: false)
        var vnMask: Bool

        @UserDefault("Settings.loadHighestVideoOnly", defaultValue: false)
        var loadHighestVideoOnly: Bool

        @UserDefault("Settings.contentMatch", defaultValue: true)
        var contentMatch: Bool

        @UserDefault("Settings.contentMatchOnlyInHDR", defaultValue: true)
        var contentMatchOnlyInHDR: Bool

        @UserDefault("Settings.continuePlay", defaultValue: true)
        var continuePlay: Bool

        @UserDefault("DLNA.uuid", defaultValue: "")
        var uuid: String

        @UserDefault("DLNA.enable", defaultValue: true)
        var enableDLNA: Bool

        @UserDefault("Settings.continouslyPlay", defaultValue: true)
        var continouslyPlay: Bool

        @UserDefault("Settings.loopPlay", defaultValue: false)
        var loopPlay: Bool

        @UserDefault("Settings.play.autoSkip", defaultValue: true)
        var autoSkip: Bool

        @UserDefault("Settings.showRelatedVideoInCurrentVC", defaultValue: true)
        var showRelatedVideoInCurrentVC: Bool

        @UserDefault("Settings.requestHotWithoutCookie", defaultValue: false)
        var requestHotWithoutCookie: Bool

        @UserDefault("Settings.arealimit.unlock", defaultValue: false)
        var areaLimitUnlock: Bool

        @UserDefault("Settings.arealimit.customServer", defaultValue: "")
        var areaLimitCustomServer: String

        @UserDefault("Settings.ui.sideMenuAutoSelectChange", defaultValue: false)
        var sideMenuAutoSelectChange: Bool

        @UserDefault("Settings.showCover", defaultValue: false)
        var showCover: Bool

        @UserDefaultCodable("Settings.featuredDurationLimit", defaultValue: .minutes10)
        var featuredDurationLimit: FeaturedDurationLimit

        @UserDefaultCodable("Settings.SponsorBlockType", defaultValue: SponsorBlockType.none)
        var enableSponsorBlock: SponsorBlockType

        @UserDefault("Settings.danmuFilter", defaultValue: false)
        var enableDanmuFilter: Bool

        @UserDefault("Settings.danmuRemoveDup", defaultValue: false)
        var enableDanmuRemoveDup: Bool

        @UserDefaultCodable("Settings.danmuAlpha", defaultValue: .alpha_10)
        var danmuAlpha: DanmuAlpha

        @UserDefaultCodable("Settings.danmuStrokeWidth", defaultValue: .width_20)
        var danmuStrokeWidth: DanmuStrokeWidth

        @UserDefaultCodable("Settings.danmuStrokeAlpha", defaultValue: .alpha_08)
        var danmuStrokeAlpha: DanmuStrokeAlpha

        @UserDefaultCodable("Search.histories", defaultValue: [])
        var searchHistories: [String]
    }

    static var displayStyle: FeedDisplayStyle {
        get { storage.withLock { $0.displayStyle } }
        set { storage.withLock { $0.displayStyle = newValue } }
    }

    static var direatlyEnterVideo: Bool {
        get { storage.withLock { $0.direatlyEnterVideo } }
        set { storage.withLock { $0.direatlyEnterVideo = newValue } }
    }

    static var mediaQuality: MediaQualityEnum {
        get { storage.withLock { $0.mediaQuality } }
        set { storage.withLock { $0.mediaQuality = newValue } }
    }

    static var mediaPlayerSpeed: PlaySpeed {
        get { storage.withLock { $0.mediaPlayerSpeed } }
        set { storage.withLock { $0.mediaPlayerSpeed = newValue } }
    }

    static var danmuArea: DanmuArea {
        get { storage.withLock { $0.danmuArea } }
        set { storage.withLock { $0.danmuArea = newValue } }
    }

    static var danmuSize: DanmuSize {
        get { storage.withLock { $0.danmuSize } }
        set { storage.withLock { $0.danmuSize = newValue } }
    }

    static var danmuAILevel: Int32 {
        get { storage.withLock { $0.danmuAILevel } }
        set { storage.withLock { $0.danmuAILevel = newValue } }
    }

    static var danmuDuration: Double {
        get { storage.withLock { $0.danmuDuration } }
        set { storage.withLock { $0.danmuDuration = newValue } }
    }

    static var audioPreferences: [AudioPreference] {
        get {
            storage.withLock {
                guard UserDefaults.standard.object(forKey: "Settings.audioPreferences") != nil else {
                    return AudioPreference.migratedOrder(legacyEnabled: $0.losslessAudio)
                }
                return $0.audioPreferences
            }
        }
        set { storage.withLock { $0.audioPreferences = newValue } }
    }

    static var preferAvc: Bool {
        get { storage.withLock { $0.preferAvc } }
        set { storage.withLock { $0.preferAvc = newValue } }
    }

    static var videoCodecPreference: VideoCodecPreference {
        get { storage.withLock { $0.preferAvc ? .avc : $0.videoCodecPreference } }
        set {
            storage.withLock {
                $0.preferAvc = false
                $0.videoCodecPreference = newValue
            }
        }
    }

    static var disableAV1: Bool {
        get { storage.withLock { $0.disableAV1 } }
        set { storage.withLock { $0.disableAV1 = newValue } }
    }

    static var multiCDNEnabled: Bool {
        get { storage.withLock { $0.multiCDNEnabled } }
        set { storage.withLock { $0.multiCDNEnabled = newValue } }
    }

    static var danmuMask: Bool {
        get { storage.withLock { $0.danmuMask } }
        set {
            storage.withLock { $0.danmuMask = newValue }
            NotificationCenter.default.post(name: .danmuMaskChanged, object: nil)
        }
    }

    static var vnMask: Bool {
        get { storage.withLock { $0.vnMask } }
        set { storage.withLock { $0.vnMask = newValue } }
    }

    static var loadHighestVideoOnly: Bool {
        get { storage.withLock { $0.loadHighestVideoOnly } }
        set { storage.withLock { $0.loadHighestVideoOnly = newValue } }
    }

    static var contentMatch: Bool {
        get { storage.withLock { $0.contentMatch } }
        set { storage.withLock { $0.contentMatch = newValue } }
    }

    static var contentMatchOnlyInHDR: Bool {
        get { storage.withLock { $0.contentMatchOnlyInHDR } }
        set { storage.withLock { $0.contentMatchOnlyInHDR = newValue } }
    }

    static var continuePlay: Bool {
        get { storage.withLock { $0.continuePlay } }
        set { storage.withLock { $0.continuePlay = newValue } }
    }

    static var uuid: String {
        get { storage.withLock { $0.uuid } }
        set { storage.withLock { $0.uuid = newValue } }
    }

    static var enableDLNA: Bool {
        get { storage.withLock { $0.enableDLNA } }
        set { storage.withLock { $0.enableDLNA = newValue } }
    }

    static var continouslyPlay: Bool {
        get { storage.withLock { $0.continouslyPlay } }
        set { storage.withLock { $0.continouslyPlay = newValue } }
    }

    static var loopPlay: Bool {
        get { storage.withLock { $0.loopPlay } }
        set { storage.withLock { $0.loopPlay = newValue } }
    }

    static var autoSkip: Bool {
        get { storage.withLock { $0.autoSkip } }
        set { storage.withLock { $0.autoSkip = newValue } }
    }

    static var showRelatedVideoInCurrentVC: Bool {
        get { storage.withLock { $0.showRelatedVideoInCurrentVC } }
        set { storage.withLock { $0.showRelatedVideoInCurrentVC = newValue } }
    }

    static var requestHotWithoutCookie: Bool {
        get { storage.withLock { $0.requestHotWithoutCookie } }
        set { storage.withLock { $0.requestHotWithoutCookie = newValue } }
    }

    static var areaLimitUnlock: Bool {
        get { storage.withLock { $0.areaLimitUnlock } }
        set { storage.withLock { $0.areaLimitUnlock = newValue } }
    }

    static var areaLimitCustomServer: String {
        get { storage.withLock { $0.areaLimitCustomServer } }
        set { storage.withLock { $0.areaLimitCustomServer = newValue } }
    }

    static var sideMenuAutoSelectChange: Bool {
        get { storage.withLock { $0.sideMenuAutoSelectChange } }
        set { storage.withLock { $0.sideMenuAutoSelectChange = newValue } }
    }

    static var showCover: Bool {
        get { storage.withLock { $0.showCover } }
        set { storage.withLock { $0.showCover = newValue } }
    }

    static var featuredDurationLimit: FeaturedDurationLimit {
        get { storage.withLock { $0.featuredDurationLimit } }
        set { storage.withLock { $0.featuredDurationLimit = newValue } }
    }

    static var enableSponsorBlock: SponsorBlockType {
        get { storage.withLock { $0.enableSponsorBlock } }
        set { storage.withLock { $0.enableSponsorBlock = newValue } }
    }

    static var enableDanmuFilter: Bool {
        get { storage.withLock { $0.enableDanmuFilter } }
        set { storage.withLock { $0.enableDanmuFilter = newValue } }
    }

    static var enableDanmuRemoveDup: Bool {
        get { storage.withLock { $0.enableDanmuRemoveDup } }
        set { storage.withLock { $0.enableDanmuRemoveDup = newValue } }
    }

    static var danmuAlpha: DanmuAlpha {
        get { storage.withLock { $0.danmuAlpha } }
        set { storage.withLock { $0.danmuAlpha = newValue } }
    }

    static var danmuStrokeWidth: DanmuStrokeWidth {
        get { storage.withLock { $0.danmuStrokeWidth } }
        set { storage.withLock { $0.danmuStrokeWidth = newValue } }
    }

    static var danmuStrokeAlpha: DanmuStrokeAlpha {
        get { storage.withLock { $0.danmuStrokeAlpha } }
        set { storage.withLock { $0.danmuStrokeAlpha = newValue } }
    }

    static var searchHistories: [String] {
        get { storage.withLock { $0.searchHistories } }
        set { storage.withLock { $0.searchHistories = newValue } }
    }
}

extension Settings {
    static func addHistory(_ query: String, limitSize: Int = 6) {
        if query.isEmpty {
            return
        }

        storage.withLock { settings in
            var histories = settings.searchHistories
            if histories.first == query { return }

            if let i = histories.firstIndex(of: query) {
                histories.remove(at: i)
            }

            histories.insert(query, at: 0)
            if histories.count > limitSize {
                histories.removeLast()
            }
            settings.searchHistories = histories
        }
    }

    static func clearHistory() {
        Settings.searchHistories = []
    }
}

struct MediaQuality {
    var qn: Int
    var fnval: Int
}

enum SponsorBlockType: String, Codable, CaseIterable, Sendable {
    case none
    case jump
    case tip

    var title: String {
        switch self {
        case .none:
            return "关"
        case .jump:
            return "自动跳过"
        case .tip:
            return "手动跳过"
        }
    }
}

enum DanmuArea: Codable, CaseIterable, Sendable {
    case style_75
    case style_50
    case style_25
    case style_0
}

enum DanmuSize: String, Codable, CaseIterable, Sendable {
    case size_25
    case size_31
    case size_36
    case size_42
    case size_48
    case size_57

    var title: String {
        return "\(Int(size)) pt"
    }

    var size: CGFloat {
        switch self {
        case .size_25:
            return 25
        case .size_31:
            return 31
        case .size_36:
            return 36
        case .size_42:
            return 42
        case .size_48:
            return 48
        case .size_57:
            return 57
        }
    }
}

enum DanmuAlpha: Double, Codable, CaseIterable, Sendable {
    case alpha_03 = 0.3
    case alpha_04 = 0.4
    case alpha_05 = 0.5
    case alpha_06 = 0.6
    case alpha_07 = 0.7
    case alpha_08 = 0.8
    case alpha_09 = 0.9
    case alpha_10 = 1.0

    var title: String {
        return String(format: "%.1f", rawValue)
    }
}

enum DanmuStrokeWidth: Double, Codable, CaseIterable, Sendable {
    case width_0 = 0.0
    case width_05 = 0.5
    case width_10 = 1.0
    case width_15 = 1.5
    case width_20 = 2.0

    var title: String {
        return String(format: "%.1f", rawValue)
    }
}

enum DanmuStrokeAlpha: Double, Codable, CaseIterable, Sendable {
    case alpha_00 = 0.0
    case alpha_01 = 0.1
    case alpha_02 = 0.2
    case alpha_03 = 0.3
    case alpha_04 = 0.4
    case alpha_05 = 0.5
    case alpha_06 = 0.6
    case alpha_07 = 0.7
    case alpha_08 = 0.8
    case alpha_09 = 0.9
    case alpha_10 = 1.0

    var title: String {
        return String(format: "%.1f", rawValue)
    }
}

extension DanmuArea {
    var title: String {
        switch self {
        case .style_75:
            return "3/4屏"
        case .style_50:
            return "半屏"
        case .style_25:
            return "1/4屏"
        case .style_0:
            return "不限制"
        }
    }

    var percent: CGFloat {
        switch self {
        case .style_75:
            return 0.75
        case .style_50:
            return 0.5
        case .style_25:
            return 0.25
        case .style_0:
            return 1
        }
    }
}

enum FeaturedDurationLimit: Codable, CaseIterable, Equatable, Sendable {
    case minutes3
    case minutes5
    case minutes10
    case minutes15
    case unlimited
}

extension FeaturedDurationLimit {
    var title: String {
        switch self {
        case .minutes3:
            return "3 分钟"
        case .minutes5:
            return "5 分钟"
        case .minutes10:
            return "10 分钟"
        case .minutes15:
            return "15 分钟"
        case .unlimited:
            return "不限"
        }
    }

    var maxDuration: Int? {
        switch self {
        case .minutes3:
            return 3 * 60
        case .minutes5:
            return 5 * 60
        case .minutes10:
            return 10 * 60
        case .minutes15:
            return 15 * 60
        case .unlimited:
            return nil
        }
    }
}

enum MediaQualityEnum: Codable, CaseIterable, Sendable {
    case highest
    case quality_1080p
    case quality_2160p
    case quality_hdr_dolby
    case quality_360p, quality_480p, quality_720p, quality_720p60
    case quality_1080p_standard, quality_1080p_plus
    case quality_hdr, quality_8k
}

extension MediaQualityEnum {
    var desp: String {
        switch self {
        case .highest:
            return "最高可用画质"
        case .quality_1080p:
            return "1080p"
        case .quality_2160p:
            return "4K"
        case .quality_hdr_dolby:
            return "杜比视界"
        case .quality_360p: return "360p"
        case .quality_480p: return "480p"
        case .quality_720p: return "720p"
        case .quality_720p60: return "720p 60帧"
        case .quality_1080p_standard: return "1080p"
        case .quality_1080p_plus: return "1080p 高码率"
        case .quality_hdr: return "HDR"
        case .quality_8k: return "8K"
        }
    }

    var qn: Int {
        switch self {
        case .highest:
            return 127
        case .quality_1080p:
            return 116
        case .quality_2160p:
            return 120
        case .quality_hdr_dolby:
            return 126
        case .quality_360p: return 16
        case .quality_480p: return 32
        case .quality_720p: return 64
        case .quality_720p60: return 74
        case .quality_1080p_standard: return 80
        case .quality_1080p_plus: return 112
        case .quality_hdr: return 125
        case .quality_8k: return 127
        }
    }

    var fnval: Int {
        switch self {
        case .highest:
            return 3024
        case .quality_1080p:
            return 16
        case .quality_2160p:
            return 144
        case .quality_hdr_dolby:
            return 976
        case .quality_360p, .quality_480p, .quality_720p, .quality_720p60,
             .quality_1080p_standard, .quality_1080p_plus, .quality_hdr, .quality_8k:
            return 3024
        }
    }
}

enum VideoCodecPreference: String, Codable, CaseIterable, Sendable {
    case automatic, hevc, avc, av1

    var title: String {
        switch self {
        case .automatic: return "自动选择编码"
        case .hevc: return "HEVC 优先"
        case .avc: return "AVC 优先"
        case .av1: return "AV1 优先"
        }
    }

    func matches(_ codec: String) -> Bool {
        let codec = codec.lowercased()
        switch self {
        case .automatic: return true
        case .avc: return codec.hasPrefix("avc")
        case .hevc: return ["hev", "hvc", "dvh", "dvhe"].contains { codec.hasPrefix($0) }
        case .av1: return codec.hasPrefix("av01")
        }
    }

    func select<Stream>(from streams: [Stream], codec: (Stream) -> String) -> [Stream] {
        guard self != .automatic else { return streams }
        for preference in [self, .avc, .av1, .hevc] {
            let matches = streams.filter { preference.matches(codec($0)) }
            if !matches.isEmpty { return matches }
        }
        return []
    }
}
