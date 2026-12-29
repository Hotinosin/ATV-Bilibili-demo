//
//  BilibiliVideoResourceLoaderDelegate.swift
//  MPEGDASHAVPlayerDemo
//
//  Created by yicheng on 2022/08/20.
//  Copyright © 2022 yicheng. All rights reserved.
//

import Alamofire
// ## [2026-12-30]
// - Expose the stream selected by the loader to the quality menu.
import AVFoundation
import BiliNetwork
import SwiftyJSON
import UIKit
import Synchronization

// Configuration is private and frozen before publication. Runtime cache and
// diagnostics use Mutex; SIDX work belongs to its actor. Server lifetime is
// confined to initialization/deinitialization, never asynchronous requests.
final class BilibiliVideoResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    enum URLs {
        static let customScheme = "atv"
        static let customPrefix = customScheme + "://list/"
        static let play = customPrefix + "play"
        static let customSubtitlePrefix = customScheme + "://subtitle/"
        static let customDashPrefix = customScheme + "://dash/"
    }

    struct PlaybackInfo {
        let info: VideoPlayURLInfo.DashInfo.DashMediaInfo
        let url: String
        let duration: Int
    }

    private var audioPlaylist = ""
    private var videoPlaylist = ""
    private var backupVideoPlaylist = ""
    private var masterPlaylist = ""

    private let badRequestErrorCode = 455

    private var playlists = [String]()
    private let subtitles = Mutex<[String: String]>([:])
    private var videoInfo = [PlaybackInfo]()
    private var primaryAudioInfo: VideoPlayURLInfo.DashInfo.DashMediaInfo?
    private let warmSegments = Mutex<[String: Data]>([:])
    // Keep SIDX selection scoped to this playback session. A shared cache can
    // leak the CDN chosen for one player into another concurrent player (for
    // example, picture-in-picture) because preferredHost is not part of the
    // media-info cache key.
    private let segmentInfoCache = SidxDownloader(maxEntries: 16)
    private var hasAudioInMasterListAdded = false
    private var audioRenditionIndex = 0
    private(set) var playInfo: VideoPlayURLInfo?
    private var hasSubtitle = false
    private var httpServer = HttpServer()
    private var aid = 0
    private(set) var httpPort = 0
    private(set) var startupError: String?
    private(set) var isHDR = false
    var primaryVideoStream: VideoPlayURLInfo.DashInfo.DashMediaInfo? { videoInfo.first?.info }
    var videoFormatLabel: String? {
        switch primaryVideoStream?.id {
        case 126: return "杜比视界"
        case 125: return "HDR"
        default: return nil
        }
    }
    /// 首选视频流的全部 CDN 候选，按 host 去重，供 CDNDiagnostics 实测
    private(set) var cdnCandidates = [String]()
    /// 首选视频流的声明带宽（bps），access log 的 indicatedBitrate 尚未就绪时作健康检测兜底
    private(set) var primaryVideoBandwidth = 0
    /// 最近一次生成媒体播放列表时实际选用的分片 host
    private let segmentHost = Mutex<String?>(nil)
    var currentSegmentHost: String? { segmentHost.withLock { $0 } }
    /// 播放中途检测到当前 host 吞吐撑不住时，外部（BVideoPlayPlugin）指定的优先 host，
    /// sidx 探测会把它排到候选队首，覆盖默认 URL 顺序
    private var preferredHost: String?
    private let transportMode: MediaTransportMode
    private let mediaRegistry = MediaProxyRegistry()
    private let transportCancelled = Mutex(false)
    private let publishedMediaTransport = Mutex<MediaTransportMode?>(nil)
    var isMediaTransportActive: Bool { !transportCancelled.withLock { $0 } }
    var effectiveTransportMode: MediaTransportMode { httpPort > 0 ? transportMode : .direct }
    var playbackTransportMode: MediaTransportMode { publishedMediaTransport.withLock { $0 } ?? effectiveTransportMode }
    init(info: VideoPlayURLInfo, subtitles: [SubtitleData], aid: Int, maxQuality: Int? = nil, streamIndex: Int? = nil, preferredHost: String? = nil, transportMode: MediaTransportMode = .direct) {
        self.transportMode = transportMode
        super.init()
        setBilibili(info: info, subtitles: subtitles, aid: aid, maxQuality: maxQuality, streamIndex: streamIndex, preferredHost: preferredHost)
    }
    deinit {
        cancelPendingIndexLoads()
        mediaRegistry.cancelAll()
        httpServer.stop()
    }

    func cancelMediaTransport() {
        transportCancelled.withLock { $0 = true }
        mediaRegistry.cancelAll()
        httpServer.stop()
    }

    var infoDebugText: String {
        let videoCodec = playInfo?.dash.video.map({ $0.codecs }).prefix(5).joined(separator: ",") ?? "nil"
        let audioCodec = playInfo?.dash.audio?.map({ $0.codecs }).prefix(5).joined(separator: ",") ?? "nil"
        return "video codecs: \(videoCodec), audio: \(audioCodec)"
    }

    // 黑名单：不支持的编码
    // 注：经过测试，avc1.640034 (H.264 High 5.2) 在现代设备上是支持的，已移除
    let videoCodecBlackList: [String] = []

    private func reset() {
        playlists.removeAll()
        primaryAudioInfo = nil
        audioRenditionIndex = 0
        hasAudioInMasterListAdded = false
        masterPlaylist = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-INDEPENDENT-SEGMENTS


        """
    }

    /// DASH manifest 的 bandwidth 是平均码率，而 HLS 的 BANDWIDTH 要求的是分片峰值码率。
    /// 直接照搬会让 CoreMedia 每拉一个分片都判定 "Segment exceeds specified bandwidth for
    /// variant" (-12318) 并自行上调内部估计，ABR 从起播起就在用错误的依据决策。
    ///
    /// 实测 B 站分片的峰值约为平均的 1.5 倍：785kbps 的流被上调到 1.21Mbps，
    /// 3.17Mbps 的流被上调到 4.81Mbps。真实平均值仍通过 AVERAGE-BANDWIDTH 如实声明，
    /// 稳态选流靠它，所以这里的峰值宁可略高。
    private static func peakBandwidth(forAverage average: Int) -> Int {
        return Int(Double(average) * 1.5)
    }

    private func addVideoPlayBackInfo(info: VideoPlayURLInfo.DashInfo.DashMediaInfo, url: String, duration: Int) {
        let subtitlePlaceHolder = hasSubtitle ? ",SUBTITLES=\"subs\"" : ""
        let isDolby = info.id == MediaQualityEnum.quality_hdr_dolby.qn
        let isHDR10 = info.id == 125
        // hdr 10 formate exp: hev1.2.4.L156.90
        //  Codec.Profile.Flags.TierLevel.Constraints
        let isHDR = isDolby || isHDR10
        if isHDR {
            self.isHDR = true
        }
        var videoRange = isHDR ? "HLG" : "SDR"
        var codecs = info.codecs
        var supplementCodesc = ""
        // TODO: Need update all codecs with https://developer.apple.com/documentation/http_live_streaming/http_live_streaming_hls_authoring_specification_for_apple_devices/hls_authoring_specification_for_apple_devices_appendixes
        var framerate = info.frame_rate ?? "25"
        if isHDR10 {
            videoRange = "PQ"
            if let value = Double(framerate), value <= 30 {} else {
                framerate = "30"
            }
        }
        if codecs == "dvh1.08.07" || codecs == "dvh1.08.03" {
            supplementCodesc = codecs + "/db4h"
            codecs = "hvc1.2.4.L153.b0"
            videoRange = "HLG"
        } else if codecs == "dvh1.08.06" {
            supplementCodesc = codecs + "/db1p"
            codecs = "hvc1.2.4.L150"
            videoRange = "PQ"
        } else if codecs.hasPrefix("dvh1.05") {
            videoRange = "PQ"
        } else if isHDR {
            Logger.warn("unknown hdr codecs: \(codecs)")
        }

        if let value = Double(framerate), value >= 60 {
            framerate = "60"
        }

        if supplementCodesc.count > 0 {
            supplementCodesc = ",SUPPLEMENTAL-CODECS=\"\(supplementCodesc)\""
        }
        let resolution = Self.validVideoResolution(width: info.width, height: info.height).map { ",RESOLUTION=\($0)" } ?? ""
        let content = """
        #EXT-X-STREAM-INF:AUDIO="audio"\(subtitlePlaceHolder),CODECS="\(codecs)"\(supplementCodesc)\(resolution),FRAME-RATE=\(framerate),BANDWIDTH=\(Self.peakBandwidth(forAverage: info.bandwidth)),AVERAGE-BANDWIDTH=\(info.bandwidth),VIDEO-RANGE=\(videoRange)
        \(URLs.customDashPrefix)\(videoInfo.count)?codec=\(info.codecs)&rate=\(info.frame_rate ?? framerate)&width=\(info.width ?? 0)&host=\(URL(string: url)?.host ?? "none")&range=\(info.id)

        """
        masterPlaylist.append(content)
        videoInfo.append(PlaybackInfo(info: info, url: url, duration: duration))
    }

    private func collectCDNCandidates(from video: VideoPlayURLInfo.DashInfo.DashMediaInfo?) {
        guard let video else {
            cdnCandidates = []
            primaryVideoBandwidth = 0
            return
        }
        primaryVideoBandwidth = video.bandwidth
        var seenHosts = Set<String>()
        cdnCandidates = video.playableURLs.filter { url in
            guard let host = URLComponents(string: url)?.host else { return false }
            return seenHosts.insert(host).inserted
        }

        let detail = cdnCandidates
            .map { url in
                let host = URLComponents(string: url)?.host ?? "?"
                return BVideoUrlUtils.isPCDN(url) ? "  PCDN \(host)" : "  \(host)"
            }
            .joined(separator: "\n")
        Logger.info("cdn candidates for qn \(video.id) (\(video.bandwidth / 1000)kbps):\n\(detail)")
    }

    private func getVideoPlayList(info: PlaybackInfo) async -> String {
        let sidxResult = await segmentInfoCache.sidx(from: info.info, preferredHost: preferredHost)
        let inits = info.info.segment_base.initialization.components(separatedBy: "-")
        guard let moovIdxStr = inits.last,
              let moovIdx = Int(moovIdxStr),
              let moovOffset = inits.first,
              let moovStart = Int(moovOffset), moovStart >= 0, moovIdx >= 0,
              let offsetStr = info.info.segment_base.index_range.components(separatedBy: "-").last,
              var offset = Int(offsetStr),
              let sidxResult = sidxResult
        else {
            segmentHost.withLock { $0 = URLComponents(string: info.url)?.host }
            recordMediaPlaylistTransport(usesProxy: false)
            return """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:\(info.duration)
            #EXT-X-MEDIA-SEQUENCE:1
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-PLAYLIST-TYPE:VOD
            #EXTINF:\(info.duration)
            \(info.url)
            #EXT-X-ENDLIST
            """
        }

        // 使用 sidx 实际下载成功的 URL——它已经完成了对 CDN 可用性的探测，
        // 首选 CDN 挂掉时 segment 会整体切到探测成功的备用 URL
        let segment = sidxResult.sidx
        let segmentURL = sidxResult.url
        if let totalLength = sidxResult.totalLength, totalLength > 0,
           let entry = mediaRegistry.snapshot(for: info.info),
           case let .single(indexRange) = MediaRangeParsing.parse(header: "bytes=\(info.info.segment_base.index_range)", fileLength: nil) {
            await entry.downloader.setTrustAnchor(range: indexRange, bytes: sidxResult.indexBytes)
            await entry.downloader.updateKnownTotal(totalLength)
            entry.setTotalLength(totalLength)
        }
        let proxyURL = sidxResult.totalLength != nil ? mediaTransportURL(for: info.info) : nil
        let mediaURL = proxyURL ?? segmentURL
        let initializationRange = "\(moovOffset)-\(moovStart + moovIdx)"
        let cachedInitialization = cachedSegmentURL(url: segmentURL, range: initializationRange)
        var usesProxy = cachedInitialization == nil && proxyURL != nil
        segmentHost.withLock { $0 = URLComponents(string: segmentURL)?.host }
        var playList = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:\(segment.maxSegmentDuration() ?? info.duration)
        #EXT-X-MEDIA-SEQUENCE:1
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-PLAYLIST-TYPE:VOD
        \(cachedInitialization.map { "#EXT-X-MAP:URI=\"\($0)\"" } ?? "#EXT-X-MAP:URI=\"\(mediaURL)\",BYTERANGE=\"\(moovIdx + 1)@\(moovOffset)\"")

        """
        offset += 1 + segment.firstOffset
        for segInfo in segment.segments {
            let cachedURL = cachedSegmentURL(url: segmentURL, range: "\(offset)-\(offset + segInfo.size - 1)")
            if cachedURL == nil, proxyURL != nil { usesProxy = true }
            let segStr = """
            #EXTINF:\(Double(segInfo.duration) / Double(segment.timescale)),
            \(cachedURL == nil ? "#EXT-X-BYTERANGE:\(segInfo.size)@\(offset)\n\(mediaURL)" : cachedURL!)

            """
            playList.append(segStr)
            offset += (segInfo.size)
        }

        playList.append("\n#EXT-X-ENDLIST")
        recordMediaPlaylistTransport(usesProxy: usesProxy)
        return playList
    }

    private func recordMediaPlaylistTransport(usesProxy: Bool) {
        let mode = effectiveTransportMode
        // A direct rendition does not disable recovery for other published proxy renditions.
        publishedMediaTransport.withLock { current in
            if usesProxy { current = mode }
            else if current == nil { current = .direct }
        }
    }

    private func addAudioPlayBackInfo(info: VideoPlayURLInfo.DashInfo.DashMediaInfo, url: String, duration: Int) {
        guard !videoCodecBlackList.contains(info.codecs) else { return }
        let isFirst = !hasAudioInMasterListAdded
        if isFirst { primaryAudioInfo = info }
        let defaultStr = isFirst ? "YES" : "NO"

        // 构建音轨名称
        let bitrateKbps = info.bandwidth / 1000
        let codec = info.codecs.lowercased()
        let format = codec.contains("flac") ? "Hi-Res FLAC" :
            (codec.contains("ec-3") ? "Dolby Audio" : (codec.hasPrefix("mp4a") ? "AAC" : info.codecs))
        let name = "\(format) (\(bitrateKbps) kbps)"

        let content = """
        #EXT-X-MEDIA:TYPE=AUDIO,DEFAULT=\(defaultStr),AUTOSELECT=\(defaultStr),GROUP-ID="audio",LANGUAGE="zh",NAME="\(name)",URI="\(URLs.customDashPrefix)\(videoInfo.count)"

        """

        masterPlaylist.append(content)

        // 只有在真正添加音轨时才更新状态
        hasAudioInMasterListAdded = true
        audioRenditionIndex += 1
        videoInfo.append(PlaybackInfo(info: info, url: url, duration: duration))
    }

    private func addAudioPlayBackInfo(codec: String, bandwidth: Int, duration: Int, url: String) {
        let isFirst = !hasAudioInMasterListAdded
        let defaultStr = isFirst ? "YES" : "NO"

        // 构建音轨名称
        let bitrateKbps = bandwidth / 1000
        let name = "音轨 (\(bitrateKbps)kbps)"

        let content = """
        #EXT-X-MEDIA:TYPE=AUDIO,DEFAULT=\(defaultStr),AUTOSELECT=YES,GROUP-ID="audio",LANGUAGE="zh",NAME="\(name)",URI="\(URLs.customPrefix)\(playlists.count)"

        """
        masterPlaylist.append(content)

        // 只有在真正添加音轨时才更新状态
        hasAudioInMasterListAdded = true
        audioRenditionIndex += 1

        let playList = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-TARGETDURATION:\(duration)
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA-SEQUENCE:1
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:\(duration)
        \(url)
        #EXT-X-ENDLIST
        """
        playlists.append(playList)
    }

    private func addSubtitleData(lang: String, name: String, duration: Int, url: String) {
        var lang = lang
        if lang.hasPrefix("ai-") {
            lang = String(lang.dropFirst(3))
        }

        // Subtitle availability must not override the user's Off selection.
        let master = """
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",LANGUAGE="\(lang)",NAME="\(name)",AUTOSELECT=NO,DEFAULT=NO,URI="\(URLs.customPrefix)\(playlists.count)"

        """
        masterPlaylist.append(master)

        let playList = """
        #EXTM3U
        #EXT-X-TARGETDURATION:\(duration)
        #EXT-X-VERSION:3
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:\(duration),

        \(URLs.customSubtitlePrefix)\(url.addingPercentEncoding(withAllowedCharacters: .afURLQueryAllowed) ?? url)
        #EXT-X-ENDLIST

        """
        playlists.append(playList)
    }

    private func setBilibili(info: VideoPlayURLInfo, subtitles: [SubtitleData], aid: Int, maxQuality: Int? = nil, streamIndex: Int? = nil, preferredHost: String? = nil) {
        playInfo = info
        self.aid = aid
        self.preferredHost = preferredHost
        reset()
        hasSubtitle = subtitles.count > 0
        let videos = info.dash.preferredVideo(maxQuality: maxQuality, streamIndex: streamIndex).map { [$0] } ?? []

        guard !videos.isEmpty else {
            startupError = "没有可用视频流：当前画质范围内无可播放编码，请调整画质或编码设置"
            Logger.warn("[playback] no video stream matches the selected quality/codec")
            return
        }

        collectCDNCandidates(from: videos.first)

        // 添加所有 CDN 节点的 URL，让 AVPlayer 自动选择最快的
        // 这样可以解决单个 CDN 节点速度慢的问题
        for video in videos {
            for url in video.playableURLs {
                addVideoPlayBackInfo(info: video, url: url, duration: info.dash.duration)
            }
        }

        let enhancedAudio = (info.dash.dolby?.audio ?? []) + [info.dash.flac?.audio].compactMap { $0 }
        let normalAudio = (info.dash.audio ?? []).sorted { $0.bandwidth > $1.bandwidth }
        let audioPreferences = Settings.audioPreferences
        let audios = (normalAudio + enhancedAudio).enumerated().sorted {
            let left = AudioPreference.rank($0.element.codecs, order: audioPreferences)
            let right = AudioPreference.rank($1.element.codecs, order: audioPreferences)
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
        var audioIDs = Set<String>()
        for audio in audios {
            guard audioIDs.insert("\(audio.id):\(audio.codecs)").inserted,
                  let url = audio.playableURLs.first else { continue }
            addAudioPlayBackInfo(info: audio, url: url, duration: info.dash.duration)
        }

        if hasSubtitle || !videoInfo.isEmpty {
            bindHttpServer()
            do {
                try httpServer.start(0, host: "127.0.0.1")
                httpPort = try httpServer.port()
                if transportMode != .direct {
                    for media in videoInfo {
                        mediaRegistry.register(media.info, referer: Keys.referer(for: aid), mode: transportMode)
                    }
                }
                Logger.debug("[playback-proxy] listening on loopback port \(httpPort)")
            } catch {
                httpServer.stop()
                httpPort = 0
                startupError = "播放代理启动失败：\(error.localizedDescription)"
                Logger.warn("[playback-proxy] startup failed: \(error)")
            }
        }
        for subtitle in subtitles {
            if let url = subtitle.url {
                addSubtitleData(lang: subtitle.lan, name: subtitle.lan_doc, duration: info.dash.duration, url: url.absoluteString)
            }
        }

        // i-frame
        if let video = videos.last, let url = video.playableURLs.first,
           let resolution = Self.validVideoResolution(width: video.width, height: video.height) {
            let media = """
            #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\(Self.peakBandwidth(forAverage: video.bandwidth)),RESOLUTION=\(resolution),URI="\(URLs.customDashPrefix)\(videoInfo.count)"

            """
            masterPlaylist.append(media)
            videoInfo.append(PlaybackInfo(info: video, url: url, duration: info.dash.duration))
        }

        masterPlaylist.append("\n#EXT-X-ENDLIST\n")

        Logger.debug("masterPlaylist: \(masterPlaylist)")
    }

    private static func validVideoResolution(width: Int?, height: Int?) -> String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)x\(height)"
    }

    func prewarmPrimaryMediaIndexes() async {
        guard let firstVideo = videoInfo.first else { return }
        async let videoIndex = segmentInfoCache.sidx(from: firstVideo.info, preferredHost: preferredHost)
        if let primaryAudioInfo {
            async let audioIndex = segmentInfoCache.sidx(from: primaryAudioInfo, preferredHost: preferredHost)
            _ = await (videoIndex, audioIndex)
        } else {
            _ = await videoIndex
        }
    }

    private func cachedSegmentURL(url: String, range: String) -> String? {
        let key = url + "|" + range
        guard httpPort > 0, warmSegments.withLock({ $0[key] != nil }) else { return nil }
        var components = URLComponents(string: "http://127.0.0.1:\(httpPort)/warm-segment")!
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        return components.url?.absoluteString
    }

    func prewarmSegments(at seconds: Int) async {
        guard httpPort > 0, let video = videoInfo.first else { return }
        let started = ContinuousClock.now
        for info in [video.info, primaryAudioInfo].compactMap({ $0 }) {
            guard !Task.isCancelled,
                  let result = await segmentInfoCache.sidx(from: info, preferredHost: preferredHost),
                  result.sidx.timescale > 0,
                  let indexEnd = Int(info.segment_base.index_range.split(separator: "-").last ?? "") else { continue }
            let ranges = Self.warmupRanges(index: result.sidx, indexEnd: indexEnd,
                                          initialization: info.segment_base.initialization, seconds: seconds)
            for range in ranges {
                guard !Task.isCancelled, started.duration(to: .now) < .seconds(3) else { return }
                await warmSegment(url: result.url, range: range)
            }
        }
        let bytes = warmSegments.withLock { $0.values.reduce(0) { $0 + $1.count } }
        Logger.info("[warmup] prepared \(bytes) bytes near \(seconds)s")
    }

    static func warmupRanges(index: SidxParseUtil.Sidx, indexEnd: Int, initialization: String, seconds: Int) -> [String] {
        guard index.timescale > 0, indexEnd >= 0, index.firstOffset >= 0 else { return [] }
        var offset = indexEnd + 1 + index.firstOffset
        var time = Double(index.earliestPresentationTime) / Double(index.timescale)
        var ranges = [initialization]
        for segment in index.segments {
            guard segment.size > 0, segment.duration > 0, segment.type == 0 else { return ranges }
            let end = time + Double(segment.duration) / Double(index.timescale)
            if Double(max(0, seconds)) < end {
                ranges.append("\(offset)-\(offset + segment.size - 1)")
                break
            }
            offset += segment.size
            time = end
        }
        return ranges
    }

    private func warmSegment(url: String, range: String) async {
        let parts = range.split(separator: "-", omittingEmptySubsequences: false)
        let bounds = parts.compactMap { Int($0) }
        guard !Task.isCancelled, parts.count == 2, bounds.count == 2, bounds[0] >= 0, bounds[1] >= bounds[0],
              bounds[1] - bounds[0] < 2_097_152, let urlValue = URL(string: url) else { return }
        let key = url + "|" + range
        guard !warmSegments.withLock({ $0[key] != nil }) else { return }
        let count = bounds[1] - bounds[0] + 1
        guard warmSegments.withLock({ $0.values.reduce(0) { $0 + $1.count } + count <= 4_194_304 }) else { return }
        var request = URLRequest(url: urlValue)
        request.timeoutInterval = 1.5
        request.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
        request.setValue(Keys.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Keys.referer(for: aid), forHTTPHeaderField: "Referer")
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 206,
                  response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(range)/") == true else { return }
            var data = Data()
            data.reserveCapacity(count)
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < count else { return }
                data.append(byte)
            }
            try Task.checkCancellation()
            guard data.count == count else { return }
            warmSegments.withLock { cache in
                if cache.values.reduce(0, { $0 + $1.count }) + count <= 4_194_304 { cache[key] = data }
            }
        } catch {
            Logger.debug("[warmup] segment unavailable; retaining CDN playback")
        }
    }

    func cancelPendingIndexLoads() {
        let cache = segmentInfoCache
        Task {
            await cache.cancelAll()
        }
    }

    private func reportError(_ loadingRequest: AVAssetResourceLoadingRequest, withErrorCode error: Int) {
        loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: error, userInfo: nil))
    }

    private func report(_ loadingRequest: AVAssetResourceLoadingRequest, content: String) {
        if let data = content.data(using: .utf8) {
            loadingRequest.dataRequest?.respond(with: data)
            loadingRequest.finishLoading()
        } else {
            reportError(loadingRequest, withErrorCode: badRequestErrorCode)
        }
    }

    func resourceLoader(_: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool
    {
        guard let scheme = loadingRequest.request.url?.scheme, scheme == URLs.customScheme else {
            return false
        }

        // 直接在 loader 串行队列处理，避免被主线程（弹幕渲染等）阻塞。
        // playlist 相关状态在 setBilibili 中写入且发生在 setDelegate 之前，此处只读，无竞争。
        handleCustomPlaylistRequest(loadingRequest)
        return true
    }
}

private extension BilibiliVideoResourceLoaderDelegate {
    func handleCustomPlaylistRequest(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard let customUrl = loadingRequest.request.url else {
            reportError(loadingRequest, withErrorCode: badRequestErrorCode)
            return
        }
        let urlStr = customUrl.absoluteString
        Logger.debug("handleCustomPlaylistRequest: \(urlStr)")
        if urlStr == URLs.play {
            report(loadingRequest, content: masterPlaylist)
            return
        }

        if urlStr.hasPrefix(URLs.customPrefix), let index = Int(customUrl.lastPathComponent) {
            guard playlists.indices.contains(index) else {
                reportError(loadingRequest, withErrorCode: badRequestErrorCode)
                return
            }
            let playlist = playlists[index]
            report(loadingRequest, content: playlist)
            return
        }
        if urlStr.hasPrefix(URLs.customDashPrefix), let index = Int(customUrl.lastPathComponent) {
            guard videoInfo.indices.contains(index) else {
                reportError(loadingRequest, withErrorCode: badRequestErrorCode)
                return
            }
            let info = videoInfo[index]
            Task {
                report(loadingRequest, content: await getVideoPlayList(info: info))
            }
            return
        }
        if urlStr.hasPrefix(URLs.customSubtitlePrefix) {
            let url = String(urlStr.dropFirst(URLs.customSubtitlePrefix.count))
            let req = url.removingPercentEncoding ?? url
            Task {
                do {
                    if subtitles.withLock({ $0[req] }) == nil {
                        guard let subtitleURL = URL(string: req) else { throw URLError(.badURL) }
                        let content = try await WebRequest.requestSubtitle(url: subtitleURL)
                        let vtt = BVideoUrlUtils.convertToVTT(subtitle: content)
                        subtitles.withLock { $0[req] = vtt }
                    }
                    var redirectComponents = URLComponents(string: "http://127.0.0.1:\(httpPort)/subtitle")
                    redirectComponents?.queryItems = [URLQueryItem(name: "u", value: req)]
                    guard httpPort > 0,
                          let redirectURL = redirectComponents?.url
                    else { throw URLError(.badURL) }
                    let redirectRequest = URLRequest(url: redirectURL)
                    let redirectResponse = HTTPURLResponse(url: redirectURL, statusCode: 302, httpVersion: nil, headerFields: nil)

                    loadingRequest.redirect = redirectRequest
                    loadingRequest.response = redirectResponse
                    loadingRequest.finishLoading()
                    return
                } catch let err {
                    loadingRequest.finishLoading(with: err)
                }
            }
            return
        }
        reportError(loadingRequest, withErrorCode: badRequestErrorCode)
        Logger.debug("handle loading \(customUrl)")
    }

    func bindHttpServer() {
        httpServer["/media"] = { [weak self] request in
            guard let self,
                  let id = request.queryParams.first(where: { $0.0 == "id" })?.1,
                  let entry = self.mediaRegistry.snapshot(id: id) else { return .notFound() }
            guard request.method == "GET" || request.method == "HEAD" else {
                return .response(status: 405, headers: ["Allow": "GET, HEAD"])
            }
            // SIDX establishes the file length before its media playlist is published.
            // Large responses use lazy windows rather than buffering the entire file.
            let totalLength = entry.totalLength
            if request.method == "HEAD" {
                return .stream(status: 200, headers: MediaRangeResponseHeaders.head(totalLength: totalLength), contentLength: totalLength,
                               body: { AsyncThrowingStream(unfolding: { nil }) })
            }
            switch MediaRangeParsing.parse(header: request.headers["range"], fileLength: totalLength) {
            case let .single(range):
                guard totalLength != nil else { return .response(status: 503, headers: [:]) }
                return .stream(status: 206,
                               headers: MediaRangeResponseHeaders.partialContent(range: range, totalLength: totalLength),
                               contentLength: range.length,
                               body: { entry.downloader.responseBody(range: range) })
            case .missing:
                guard let totalLength, let range = try? MediaByteRange(start: 0, end: totalLength - 1) else {
                    return .response(status: 503, headers: [:])
                }
                return .stream(status: 200, headers: MediaRangeResponseHeaders.head(totalLength: totalLength),
                               contentLength: totalLength, body: { entry.downloader.responseBody(range: range) })
            case .invalid:
                return .badRequest(nil)
            case .multiUnsupported, .unsatisfiable:
                return .response(status: 416, headers: MediaRangeResponseHeaders.rangeNotSatisfiable(totalLength: totalLength))
            default:
                return .response(status: 503, headers: [:])
            }
        }
        httpServer["/warm-segment"] = { [weak self] request in
            guard let key = request.queryParams.first(where: { $0.0 == "key" })?.1,
                  let data = self?.warmSegments.withLock({ $0[key] }) else { return .notFound() }
            Logger.info("[warmup] served cached segment: \(data.count) bytes")
            return .ok(.binary(data))
        }
        httpServer["/subtitle"] = { [weak self] req in
            if let url = req.queryParams.first(where: { $0.0 == "u" })?.1 {
                if let content = self?.subtitles.withLock({ $0[url] }) {
                    return HttpResponse.ok(.text(content))
                }
            }
            return HttpResponse.notFound()
        }
    }

    private func mediaTransportURL(for info: VideoPlayURLInfo.DashInfo.DashMediaInfo) -> String? {
        // The loopback route cannot serve media ranges before the total is known.
        guard effectiveTransportMode != .direct,
              let entry = mediaRegistry.snapshot(for: info), entry.totalLength != nil else { return nil }
        return "http://127.0.0.1:\(httpPort)/media?id=\(entry.id)"
    }
}

enum BVideoUrlUtils {
    static func sortUrls(base: String, backup: [String]?) -> [String] {
        var urls = [base]
        if let backup {
            urls.append(contentsOf: backup)
        }
        // 只把 PCDN 垫底；其余保持 API 返回顺序，具体快慢交给动态测速
        return urls.enumerated()
            .sorted { (tier($0.element), $0.offset) < (tier($1.element), $1.offset) }
            .map(\.element)
    }

    // PCDN 特征：带端口，或已知的 P2P CDN 域名（部分 PCDN 域名不带端口，仅靠端口判断会漏）
    static func isPCDN(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString) else {
            return false
        }
        if components.port != nil {
            return true
        }
        guard let host = components.host?.lowercased() else {
            return false
        }
        return host.hasSuffix("szbdyd.com") || host.hasSuffix("mcdn.bilivideo.cn")
    }

    /// 0 = 普通 CDN，1 = PCDN（仅作安全策略垫底，不再做 upos/akam 等静态速度假设）
    static func tier(_ urlString: String) -> Int {
        isPCDN(urlString) ? 1 : 0
    }

    static func convertVTTFormate(_ time: CGFloat) -> String {
        let seconds = Int(time)
        let hour = seconds / 3600
        let min = (seconds % 3600) / 60
        let second = CGFloat((seconds % 3600) % 60) + time - CGFloat(Int(time))
        return String(format: "%02d:%02d:%06.3f", hour, min, second)
    }

    static func convertToVTT(subtitle: [SubtitleContent]) -> String {
        var vtt = "WEBVTT\n\n"
        for model in subtitle {
            let from = convertVTTFormate(model.from)
            let to = convertVTTFormate(model.to)
            // hours:minutes:seconds.millisecond
            vtt.append("\(from) --> \(to)\n\(model.content)\n\n")
        }
        return vtt
    }
}

extension VideoPlayURLInfo.DashInfo {
    func preferredVideo(maxQuality: Int? = nil, streamIndex: Int? = nil) -> DashMediaInfo? {
        var videos = video.filter { !Settings.disableAV1 || !$0.codecs.lowercased().hasPrefix("av01") }
        if let streamIndex, video.indices.contains(streamIndex), videos.contains(video[streamIndex]) {
            return video[streamIndex]
        }
        // Apply the quality constraint before codec fallback, so out-of-range HEVC cannot hide usable AVC.
        if let maxQuality {
            videos.removeAll { $0.id != maxQuality }
        } else {
            videos.removeAll { $0.id > Settings.mediaQuality.qn }
        }
        videos = Settings.videoCodecPreference.select(from: videos, codec: { $0.codecs })
        return videos.max {
            $0.id == $1.id ? $0.bandwidth < $1.bandwidth : $0.id < $1.id
        }
    }
}

extension VideoPlayURLInfo.DashInfo.DashMediaInfo {
    var playableURLs: [String] {
        BVideoUrlUtils.sortUrls(base: base_url, backup: backup_url)
    }

    var isAvc: Bool {
        codecs.starts(with: "avc1") || codecs.starts(with: "avc3")
    }
}

actor SidxDownloader {
    struct SidxResult {
        let sidx: SidxParseUtil.Sidx
        let url: String
        let indexBytes: Data
        let totalLength: Int64?
    }

    private enum CacheEntry {
        case inProgress(token: UUID, task: Task<SidxResult?, Never>)
        case ready(SidxResult)
    }

    // sidx 只有几 KB，用短超时的独立 Session，避免默认 60s 超时把起播卡死
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.headers = HTTPHeaders(["User-Agent": Keys.userAgent])
        return URLSession(configuration: config)
    }()

    private let maxEntries: Int
    private var cache: [VideoPlayURLInfo.DashInfo.DashMediaInfo: CacheEntry] = [:]
    private var accessOrder: [VideoPlayURLInfo.DashInfo.DashMediaInfo] = []

    init(maxEntries: Int = 16) {
        self.maxEntries = maxEntries
    }

    func sidx(from info: VideoPlayURLInfo.DashInfo.DashMediaInfo, preferredHost: String? = nil) async -> SidxResult? {
        if let cached = cache[info] {
            touch(info)
            switch cached {
            case let .ready(sidx):
                Logger.debug("sidx cache hit \(info.id)")
                return sidx
            case let .inProgress(_, task):
                Logger.debug("sidx cache wait \(info.id)")
                return await task.value
            }
        }

        let token = UUID()
        let task = Task<SidxResult?, Never> {
            guard !Task.isCancelled else { return nil }
            return await downloadSidx(info: info, preferredHost: preferredHost)
        }

        cache[info] = .inProgress(token: token, task: task)
        touch(info)

        let sidx = await task.value
        guard case let .inProgress(currentToken, _) = cache[info],
              currentToken == token
        else {
            return nil
        }
        if let sidx {
            cache[info] = .ready(sidx)
        } else {
            cache[info] = nil
            accessOrder.removeAll { $0 == info }
        }
        trimToCapacity()
        Logger.debug("get sidx \(info.id)")
        return sidx
    }

    func cancelAll() {
        for entry in cache.values {
            if case let .inProgress(_, task) = entry {
                task.cancel()
            }
        }
        cache.removeAll()
        accessOrder.removeAll()
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    private func touch(_ info: VideoPlayURLInfo.DashInfo.DashMediaInfo) {
        accessOrder.removeAll { $0 == info }
        accessOrder.append(info)
    }

    private func trimToCapacity() {
        while cache.count > maxEntries, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            if case let .inProgress(_, task) = cache[oldest] {
                task.cancel()
            }
            cache[oldest] = nil
        }
    }

    private func downloadSidx(info: VideoPlayURLInfo.DashInfo.DashMediaInfo, preferredHost: String? = nil) async -> SidxResult? {
        let range = info.segment_base.index_range
        var urls = info.playableURLs
        // sidx 只有几 KB，探测到的只是延迟不是吞吐；运行时如果发现当前 host 扛不住实际码率，
        // 由外部指定 preferredHost 时强制优先试这个 host
        if let preferredHost,
           let idx = urls.firstIndex(where: { URLComponents(string: $0)?.host == preferredHost })
        {
            urls.insert(urls.remove(at: idx), at: 0)
        }
        for url in urls.prefix(3) {
            guard !Task.isCancelled else { return nil }
            let host = URLComponents(string: url)?.host ?? url
            let start = Date()
            if let urlValue = URL(string: url),
                let res = try? await Self.downloadIndex(url: urlValue, range: range),
                !Task.isCancelled,
                let segment = SidxParseUtil.processIndexData(data: res.bytes),
                let end = Int(range.split(separator: "-").last ?? ""), end < Int.max,
                segment.firstOffset <= Int.max - end - 1,
                segment.segments.reduce(segment.firstOffset, { $0 + $1.size }) <= Int.max - end - 1
            {
                Logger.info("sidx ok in \(elapsedMs(since: start))ms from \(host)")
                return SidxResult(sidx: segment, url: url, indexBytes: res.bytes, totalLength: res.totalLength)
            }
            Logger.warn("sidx download failed in \(elapsedMs(since: start))ms on \(host), try next url")
        }
        return nil
    }

    private static func downloadIndex(url: URL, range: String) async throws -> (bytes: Data, totalLength: Int64?)? {
        let parts = range.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]),
              start >= 0, end >= start, end - start < 1_048_576 else { return nil }
        let count = end - start + 1
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse, response.statusCode == 206,
              let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
              let parsed = MediaRangeParsing.parseContentRange(contentRange),
              parsed.range.start == Int64(start), parsed.range.end == Int64(end),
              response.expectedContentLength == -1 || response.expectedContentLength == Int64(count) else { return nil }
        if let encoding = response.value(forHTTPHeaderField: "Content-Encoding"),
           encoding.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "identity" { return nil }
        var data = Data()
        data.reserveCapacity(count)
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < count else { return nil }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data.count == count ? (data, parsed.total) : nil
    }
}
