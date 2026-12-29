//
//  LivePlayerViewModel.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/13.
//  ## [2026-12-30]
//  - Keep the live line menu synchronized with the stream candidates.
//  - Load and retain bounded history for the active broadcast.
//

import Alamofire
import Foundation
import SwiftyJSON

enum LiveError: String, LocalizedError {
    case noLiving
    case noPlaybackUrl
    case fetchApiFail

    var errorDescription: String? {
        rawValue
    }
}

@MainActor
class LivePlayerViewModel {
    init(room: LiveRoom) {
        self.room = room
        roomID = room.room_id
    }

    isolated deinit {
        stop()
    }

    private var loadTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    let history = LiveDanmuHistory()
    private let historyAccount = AccountManager.currentToken?.mid
    private var broadcastStart: Int64?
    private var stopped = false

    func stop() {
        guard !stopped else { return }
        stopped = true
        loadTask?.cancel()
        retryTask?.cancel()
        loadTask = nil
        retryTask = nil
        historyTask?.cancel()
        historyTask = nil
        if let historyAccount, let broadcastStart {
            let entries = history.entries
            let room = roomID
            Task { await LiveDanmuHistoryCache.shared.save(entries, account: historyAccount, room: room, start: broadcastStart) }
        }
        danMuProvider?.stop()
        onPluginReady = nil
        onError = nil
    }

    var onPluginReady: (([CommonPlayerPlugin]) -> Void)?
    var onError: ((String) -> Void)?

    private let playPlugin = URLPlayPlugin(referer: Keys.liveReferer, isLive: true)
    private let debugPlugin = DebugPlugin()
    private weak var linePlugin: LineCandidatesPlugin?

    func start() {
        guard !stopped, loadTask == nil else { return }
        playPlugin.onPlayFail = { [weak self] in
            self?.playerDidFailToPlay()
        }

        debugPlugin.additionDebugInfo = { [weak self] in
            self?.debugInfo() ?? ""
        }

        onPluginReady?([playPlugin, debugPlugin])
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await refreshRoomsID()
                try await initPlayer()

                let danmu = await initDanmu()
                try Task.checkCancellation()
                let linePlugin = LineCandidatesPlugin(candidates: allPlayInfos) { [weak self] url in
                    self?.selectLine(url)
                }
                self.linePlugin = linePlugin
                self.onPluginReady?(danmu + [linePlugin])

                if let info = await fetchDespInfo() {
                    try Task.checkCancellation()
                    let subtitle = "\(room.ownerName)·\(info.parent_area_name) \(info.area_name)"
                    let desp = "\(info.description)\nTags:\(info.tags ?? "")"
                    let infoPlugin = BVideoInfoPlugin(title: info.title, subTitle: subtitle, desp: desp, pic: room.pic, viewPoints: nil)
                    self.onPluginReady?([infoPlugin])
                } else {
                    try Task.checkCancellation()
                    let infoPlugin = BVideoInfoPlugin(title: room.title, subTitle: nil, desp: nil, pic: room.pic, viewPoints: nil)
                    self.onPluginReady?([infoPlugin])
                }
            } catch let err {
                guard !Task.isCancelled, !stopped else { return }
                await MainActor.run {
                    self.onError?(String(describing: err))
                }
            }
        }
    }

    func playerDidFailToPlay() {
        guard !stopped else { return }
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            guard let self else { return }
            do {
                playInfos = Array(playInfos.dropFirst())
                if playInfos.isEmpty {
                    retryCount += 1
                    if retryCount > 3 {
                        await MainActor.run {
                            onError?("播放失败")
                        }
                        return
                    }
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    try await initPlayer()
                    return
                } else {
                    try await playFirstInfo()
                }
            } catch let err {
                guard !Task.isCancelled, !stopped else { return }
                await MainActor.run {
                    onError?(err.localizedDescription)
                }
            }
        }
    }

    func debugInfo() -> String {
        return "\(allPlayInfos.first?.formate ?? "") \(allPlayInfos.first?.current_qn ?? 0) retry:\(retryCount)"
    }

    private func selectLine(_ url: String) {
        guard !stopped, let selected = allPlayInfos.first(where: { $0.url == url }) else { return }
        retryTask?.cancel()
        retryCount = 0
        playInfos = [selected] + allPlayInfos.filter { $0.url != url }
        playPlugin.play(urlString: url)
    }

    func fetchDespInfo() async -> WebRequest.LiveRoomInfo? {
        return try? await WebRequest.requestLiveBaseInfo(roomID: roomID)
    }

    // Private
    private var allPlayInfos = [LivePlayUrlInfo]()
    private var playInfos = [LivePlayUrlInfo]()
    private var roomID: Int
    private let room: LiveRoom
    private var danMuProvider: LiveDanMuProvider?
    private var retryCount = 0

    private func refreshRoomsID() async throws {
        let info = try await WebRequest.requestLiveRoomInit(roomID: roomID)
        try Task.checkCancellation()
        if info.live_status != 1 {
            throw LiveError.noLiving
        }
        roomID = info.room_id
        broadcastStart = LiveDanmuHistory.broadcastStart(info.live_time)
    }

    private func initPlayer() async throws {
        allPlayInfos = []

        let payload = try await WebRequest.requestLiveStreams(roomID: roomID)
        try Task.checkCancellation()

        for stream in payload.stream {
            for content in stream.format {
                let formate = content.formatName
                let codecs = content.codec
                for codec in codecs {
                    let qn = codec.currentQn
                    let baseUrl = codec.baseurl
                    for url_info in codec.urlInfo {
                        let host = url_info.host
                        let extra = url_info.extra
                        let url = "\(host)\(baseUrl)\(extra)"
                        guard let address = URL(string: url), ["https", "http"].contains(address.scheme ?? ""),
                              address.host != nil else { continue }
                        let description = payload.g_qn_desc?.first { $0.qn == qn }?.desc
                        let range = StreamMenuLabels.dynamicRange(dolby: qn == 30000 || (codec.dolbyType ?? 0) > 0,
                                                                  hdr: (codec.hdrType ?? 0) > 0 || codec.hdrQn == qn)
                        let height = codec.mediaInfo?.height.flatMap { $0 > 0 ? "\($0)p" : nil }
                        let tags = [description ?? "画质 \(qn)", height, codec.mediaInfo?.frameRate, range]
                        let playInfo = LivePlayUrlInfo(formate: formate, url: url, current_qn: qn,
                                                       codec_name: codec.codecName, tags: tags.compactMap { $0 })
                        allPlayInfos.append(playInfo)
                    }
                }
            }
        }

        allPlayInfos.sort { a, b in
            let aPreferred = a.formate == "fmp4"
            let bPreferred = b.formate == "fmp4"
            if aPreferred != bPreferred { return aPreferred }
            return (a.current_qn ?? 0) > (b.current_qn ?? 0)
        }

        Logger.debug("all info arry:\(playInfos)")
        playInfos = allPlayInfos
        linePlugin?.updateCandidates(allPlayInfos)
        try await playFirstInfo()
    }

    func playFirstInfo() async throws {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        if let info = playInfos.first {
            Logger.debug("play => \(playInfos)")
            await MainActor.run {
                playPlugin.play(urlString: info.url)
            }
        } else {
            throw LiveError.noPlaybackUrl
        }
    }

    @MainActor private func initDanmu() async -> [CommonPlayerPlugin] {
        guard !Task.isCancelled, !stopped else { return [] }
        danMuProvider = LiveDanMuProvider(roomID: roomID, removeDup: Settings.enableDanmuRemoveDup)
        danMuProvider?.history = history
        loadHistory()
        let danmuPlugin = DanmuViewPlugin(provider: danMuProvider!)

        try? await danMuProvider?.start()
        var plugins: [CommonPlayerPlugin] = [danmuPlugin]
        if Settings.danmuMask, Settings.vnMask {
            let plugin = MaskViewPugin(maskView: danmuPlugin.danMuView, maskProvider: VMaskProvider())
            plugins.append(plugin)
        }

        return plugins
    }

    private func loadHistory() {
        let room = roomID
        let start = broadcastStart
        let account = historyAccount
        let generation = VideoActionAccount.sessionGeneration
        historyTask = Task { [weak self] in
            if let account, let start {
                let cached = await LiveDanmuHistoryCache.shared.load(account: account, room: room, start: start)
                guard !Task.isCancelled, VideoActionAccount.sessionGeneration == generation else { return }
                self?.history.merge(cached)
            }
            guard !Task.isCancelled, VideoActionAccount.sessionGeneration == generation,
                  let entries = try? await WebRequest.requestLiveDanmuHistory(roomID: room),
                  !Task.isCancelled, VideoActionAccount.sessionGeneration == generation else { return }
            self?.history.merge(entries.filter { entry in start.map { $0 <= entry.time } ?? true })
        }
    }
}

struct LivePlayUrlInfo {
    let formate: String?
    let url: String
    let current_qn: Int?
    let codec_name: String?
    let tags: [String]
}

struct LiveStreamPayload: Codable {
    let stream: [LiveStream]
    let g_qn_desc: [Quality]?

    enum CodingKeys: String, CodingKey { case stream, g_qn_desc }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        stream = try values.decode([LiveStream].self, forKey: .stream)
        g_qn_desc = try? values.decode([Quality].self, forKey: .g_qn_desc)
    }

    struct Quality: Codable {
        let qn: Int
        let desc: String?
    }
}

extension WebRequest.EndPoint {
    static let liveRoomInfo = "https://api.live.bilibili.com/room/v1/Room/get_info"
    static let liveRoomStream = "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo"
    static let liveRoomInit = "https://api.live.bilibili.com/room/v1/Room/room_init"
}

extension WebRequest {
    struct LiveRoomInfo: Codable {
        let description: String
        let parent_area_name: String
        let title: String
        let tags: String?
        let area_name: String
        let hot_words: [String]?
    }

    static func requestLiveBaseInfo(roomID: Int) async throws -> LiveRoomInfo {
        return try await request(url: EndPoint.liveRoomInfo, parameters: ["room_id": roomID])
    }

    struct LiveRoomInit: Codable {
        var live_status: Int
        var room_id: Int
        var live_time: String?
    }

    static func requestLiveRoomInit(roomID: Int) async throws -> LiveRoomInit {
        return try await request(url: EndPoint.liveRoomInfo, parameters: ["id": roomID])
    }

    static func requestLiveStreams(roomID: Int) async throws -> LiveStreamPayload {
        struct LiveRoomStreamInfo: Codable {
            let playurl_info: PlayUrlInfo

            struct PlayUrlInfo: Codable {
                let playurl: LiveStreamPayload
            }
        }
        func fetch(quality: String) async throws -> LiveStreamPayload {
            let info: LiveRoomStreamInfo = try await request(url: EndPoint.liveRoomStream,
                                                             parameters: ["room_id": roomID,
                                                                          "protocol": "1",
                                                                          "format": "0,1,2",
                                                                          "codec": "0,1",
                                                                          "qn": quality,
                                                                          "platform": "web",
                                                                          "ptype": "8",
                                                                          "dolby": "5",
                                                                          "panorama": 1])
            return info.playurl_info.playurl
        }
        if let enhanced = try? await fetch(quality: "30000"),
           enhanced.stream.contains(where: { $0.format.contains { $0.codec.contains { !$0.urlInfo.isEmpty } } }) {
            return enhanced
        }
        try Task.checkCancellation()
        return try await fetch(quality: "10000")
    }
}

struct LiveStream: Codable {
    let format: [Format]
    let protocol_name: String

    struct Format: Codable {
        let formatName: String
        let codec: [Codec]
        let masterurl: String?

        enum CodingKeys: String, CodingKey {
            case formatName = "format_name"
            case codec
            case masterurl = "master_url"
        }

        struct Codec: Codable {
            let urlInfo: [URLInfo]
            let codecName: String
            let currentQn: Int
            let baseurl: String
            let hdrQn: Int?
            let hdrType: Int?
            let dolbyType: Int?
            let mediaInfo: MediaInfo?

            enum CodingKeys: String, CodingKey {
                case urlInfo = "url_info"
                case codecName = "codec_name"
                case currentQn = "current_qn"
                case baseurl = "base_url"
                case hdrQn = "hdr_qn"
                case hdrType = "hdr_type"
                case dolbyType = "dolby_type"
                case mediaInfo = "media_info"
            }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                urlInfo = try values.decode([URLInfo].self, forKey: .urlInfo)
                codecName = try values.decode(String.self, forKey: .codecName)
                currentQn = try values.decode(Int.self, forKey: .currentQn)
                baseurl = try values.decode(String.self, forKey: .baseurl)
                hdrQn = try? values.decode(Int.self, forKey: .hdrQn)
                hdrType = try? values.decode(Int.self, forKey: .hdrType)
                dolbyType = try? values.decode(Int.self, forKey: .dolbyType)
                mediaInfo = try? values.decode(MediaInfo.self, forKey: .mediaInfo)
            }

            struct MediaInfo: Codable {
                let height: Int?
                let fps: String?

                enum CodingKeys: String, CodingKey { case height, fps }

                init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    height = try? values.decode(Int.self, forKey: .height)
                    fps = (try? values.decode(String.self, forKey: .fps))
                        ?? (try? values.decode(Double.self, forKey: .fps)).map { String($0) }
                }

                var frameRate: String? { StreamMenuLabels.frameRate(fps) }
            }

            struct URLInfo: Codable {
                let host: String
                let extra: String
            }
        }
    }
}
