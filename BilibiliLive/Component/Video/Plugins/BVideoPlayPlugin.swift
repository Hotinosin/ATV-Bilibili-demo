//
//  BVideoPlayPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/24.
//

import AVKit
import UIKit

struct VideoMediaSessionPolicy {
    private(set) var transportMode: MediaTransportMode
    private(set) var attemptedDirectRecovery = false
    private var waitingSince: TimeInterval?

    init(accelerationEnabled: Bool) {
        transportMode = accelerationEnabled ? .accelerated : .direct
    }

    mutating func beginDirectRecovery() -> Bool {
        guard transportMode == .accelerated, !attemptedDirectRecovery else { return false }
        attemptedDirectRecovery = true
        transportMode = .direct
        resetWaiting()
        return true
    }

    mutating func waitingExceeded(isWaiting: Bool, now: TimeInterval) -> Bool {
        guard transportMode == .accelerated, isWaiting else {
            resetWaiting()
            return false
        }
        if waitingSince == nil { waitingSince = now }
        return now - (waitingSince ?? now) >= 60
    }

    mutating func resetWaiting() { waitingSince = nil }
}

// ## [2026-12-30]
// - Publish the selected stream only when installing its player.
class BVideoPlayPlugin: NSObject, CommonPlayerPlugin {
    var onLoadFailure: ((String) -> Void)?
    var onRestoreSeekFailure: ((@escaping () -> Bool) -> Void)?
    var onVideoFormatChange: ((String?) -> Void)?
    var onVideoStreamInstalled: ((VideoPlayURLInfo.DashInfo.DashMediaInfo?) -> Void)?

    private weak var playerVC: AVPlayerViewController?
    private var playerDelegate: BilibiliVideoResourceLoaderDelegate?
    private let playInfo: PlayInfo
    private let playData: PlayerDetailData
    private let reportWatchHistory: Bool
    private let minimizeStalling: Bool
    private let isMuted: Bool
    private let mediaWarmupManager: PlayerMediaWarmupManager?
    private var currentQualityId: Int?
    // 记录最近一次实际用于加载的 maxQuality/streamIndex，host 切换时原样复用，
    // 不改变用户选定的固定画质与编码。
    private var lastMaxQuality: Int?
    private var lastStreamIndex: Int?

    private var networkLogTimer: Timer?
    private var lastStalls = 0
    private var lastDroppedFrames = 0
    private var cdnProbeReport = ""
    private var isProbingCDN = false

    // 运行时 CDN 健康检测：只在真实卡顿时换 host，不用 observed/indicated 比特率比
    // （indicated 常是峰值 BANDWIDTH，播放流畅时 observed 低于它完全正常）
    private var stallUnhealthyStreak = 0
    private var isEvaluatingHostSwitch = false
    private var lastHostSwitchAt: Date?
    /// 连续几次处于卡顿/等待缓冲才触发，避免单次抖动
    private let stallTriggerCount = 2
    /// 换完 host 后的冷静期，避免连续误触发
    private let hostSwitchCooldown: TimeInterval = 30
    private let networkLogInterval: TimeInterval = 5
    private var lastNetworkLogAt: TimeInterval?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var subtitlesWereDisabled = false
    private var sessionPolicy: VideoMediaSessionPolicy
    private weak var recoveringPlayer: AVPlayer?
    private var playbackWasRequested = true
    private var autoplayBeforeSession: Bool?
    private var hasInstalledPlayer = false
    private var startTask: Task<Void, Never>?
    private var waitingObservation: NSKeyValueObservation?
    private struct PlaybackState {
        let position: Double?
        let shouldResume: Bool
        let rate: Float
    }
    private var pendingStart: (player: AVPlayer, item: AVPlayerItem, generation: Int, state: PlaybackState)?

    init(playInfo: PlayInfo,
         detailData: PlayerDetailData,
         reportWatchHistory: Bool = true,
         minimizeStalling: Bool = true,
         isMuted: Bool = false,
         mediaWarmupManager: PlayerMediaWarmupManager? = nil)
    {
        self.playInfo = playInfo
        playData = detailData
        self.reportWatchHistory = reportWatchHistory
        self.minimizeStalling = minimizeStalling
        self.isMuted = isMuted
        self.mediaWarmupManager = mediaWarmupManager
        sessionPolicy = VideoMediaSessionPolicy(accelerationEnabled: Settings.multiCDNEnabled)
        currentQualityId = playData.videoPlayURLInfo.quality
    }

    isolated deinit {
        networkLogTimer?.invalidate()
        loadTask?.cancel()
        startTask?.cancel()
        playerDelegate?.cancelMediaTransport()
    }

    /// 供 DebugPlugin 浮层显示的网络诊断信息
    var networkDebugInfo: String {
        var lines = [String]()
        if let host = playerDelegate?.currentSegmentHost {
            lines.append("segment host: \(host)")
        }
        if !cdnProbeReport.isEmpty {
            lines.append(cdnProbeReport)
        }
        return lines.joined(separator: "\n")
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
        if let common = playerVC.parent as? CommonPlayerViewController {
            if autoplayBeforeSession == nil { autoplayBeforeSession = common.autoPlayWhenReady }
            // This session owns ready/seek/play ordering; never re-enable autoplay from a queued defer.
            common.autoPlayWhenReady = false
        }
        playerVC.player = nil
        startLoad(urlInfo: playData.videoPlayURLInfo, playerInfo: playData.playerInfo)
    }

    func playerWillStart(player: AVPlayer) {
        guard startTask == nil, let pendingStart, pendingStart.generation == loadGeneration,
              pendingStart.player === player,
              let item = player.currentItem, pendingStart.item === item else { return }
        let generation = pendingStart.generation
        let state = pendingStart.state
        startTask = Task { @MainActor [weak self, weak player, weak item] in
            guard let self else { return }
            defer {
                if !Task.isCancelled, self.loadGeneration == generation { self.startTask = nil }
            }
            guard let player, let item,
                  let playerVC = try? self.ensureActiveLoad(generation),
                  playerVC.player === player, player.currentItem === item else { return }
            guard item.status == .failed || player.timeControlStatus == .paused else {
                self.pendingStart = nil
                self.playbackWasRequested = true
                return
            }
            player.defaultRate = state.rate
            let finished: Bool
            if let position = state.position, item.status != .failed {
                finished = await player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            } else {
                finished = true
            }
            guard let playerVC = try? self.ensureActiveLoad(generation),
                  playerVC.player === player, player.currentItem === item else { return }
            // Keep the requested position available if item failure triggers a direct reload.
            if item.status == .failed, self.tryRecoverFromFailure(player: player) { return }
            self.pendingStart = nil
            let playbackStatus = player.timeControlStatus
            if playbackStatus == .playing {
                self.playbackWasRequested = true
                return
            }
            guard finished, item.status == .readyToPlay else {
                self.playbackWasRequested = playbackStatus == .waitingToPlayAtSpecifiedRate && item.status != .failed
                // An interrupted seek may have been superseded by a native scrub.
                // Leave the controls alone rather than retrying or reloading over it.
                Logger.warn("[player] playback position restoration did not finish")
                self.onRestoreSeekFailure? { [weak self, weak player, weak item] in
                    guard let self, let player, let item else { return false }
                    return self.loadGeneration == generation && self.playerVC?.player === player
                        && player.currentItem === item && player.timeControlStatus != .playing
                }
                return
            }
            if playbackStatus != .paused {
                self.playbackWasRequested = true
            } else if state.shouldResume, self.playbackWasRequested {
                player.playImmediately(atRate: player.defaultRate)
            }
        }
    }

    func playerDidStart(player: AVPlayer) {
        guard playerVC?.player === player else { return }
        playbackWasRequested = true
        // A positive rate can be reported before AVPlayer starts rendering.
        if player.timeControlStatus == .playing, pendingStart?.player === player {
            startTask?.cancel()
            startTask = nil
            pendingStart = nil
        }
    }

    func playerDidPause(player: AVPlayer) {
        guard playerVC?.player === player,
              player.currentItem?.status != .failed,
              player.timeControlStatus == .paused else { return }
        playbackWasRequested = false
    }

    func playerDidCleanUp(player: AVPlayer) {
        // Common also calls this for an old player during a same-plugin replacement.
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func playerDidEnd(player: AVPlayer) {
        reportProgress(player: player)
    }

    private func reportProgress(player: AVPlayer) {
        guard reportWatchHistory else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds > 0 else { return }
        WebRequest.reportWatchHistory(aid: playData.aid, cid: playData.cid, currentTime: Int(seconds), epid: playData.epid, seasonId: playData.seasonId, subType: playData.subType)
    }

    func addMenuItems(current: inout [UIMenuElement]) -> [UIMenuElement] {
        guard sessionPolicy.transportMode == .direct else { return [] }
        // 挂进「播放设置」，与 Debug 并列（依赖 SpeedChangerPlugin 先创建 setting 菜单）
        let action = UIAction(title: isProbingCDN ? "CDN 测速中…" : "CDN 测速",
                              image: UIImage(systemName: "speedometer"))
        { [weak self] _ in
            self?.probeCDN()
        }
        if let setting = current.compactMap({ $0 as? UIMenu })
            .first(where: { $0.identifier == UIMenu.Identifier(rawValue: "setting") }),
            let index = current.firstIndex(of: setting)
        {
            current[index] = setting.replacingChildren(setting.children + [action])
            return []
        }
        return []
    }

    private func probeCDN() {
        guard !isProbingCDN else { return }
        let candidates = playerDelegate?.cdnCandidates ?? []
        guard !candidates.isEmpty else {
            cdnProbeReport = "无候选 CDN"
            return
        }
        let currentHost = playerDelegate?.currentSegmentHost
        isProbingCDN = true
        cdnProbeReport = "CDN 测速中…"
        Task { @MainActor [weak self] in
            let report = await CDNDiagnostics.run(urls: candidates, currentHost: currentHost)
            self?.cdnProbeReport = report
            self?.isProbingCDN = false
        }
    }

    private func startNetworkLogging() {
        guard networkLogTimer == nil else { return }
        networkLogTimer = Timer.scheduledTimer(withTimeInterval: networkLogInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.logNetworkStatus() }
        }
    }

    private func stopNetworkLogging() {
        networkLogTimer?.invalidate()
        networkLogTimer = nil
        lastNetworkLogAt = nil
    }

    private func shouldLogNetworkStatus(now: TimeInterval, hasAnomaly: Bool) -> Bool {
        #if DEBUG
            return true
        #else
            if hasAnomaly || lastNetworkLogAt == nil || now - (lastNetworkLogAt ?? 0) >= 60 {
                lastNetworkLogAt = now
                return true
            }
            return false
        #endif
    }

    private func logNetworkStatus() {
        guard let player = playerVC?.player,
              let item = player.currentItem
        else { return }
        if checkWaitingRecovery(player: player, now: ProcessInfo.processInfo.systemUptime) { return }
        guard let event = item.accessLog()?.events.last else { return }
        // event.uri 是内部 variant playlist 的地址（我们用的是自定义 atv://dash/N scheme），
        // 解析出来的 host 恒为 "dash"，跟实际连的 CDN 无关；真实 host 记录在 playerDelegate 里。
        let host = playerDelegate?.currentSegmentHost ?? "-"
        let stalls = event.numberOfStalls
        let dropped = event.numberOfDroppedVideoFrames
        let tcs = player.timeControlStatus
        let buffered = bufferedSeconds(of: item)
        let stallDelta = stalls - lastStalls
        let hasAnomaly = stallDelta > 0 || dropped > lastDroppedFrames || tcs == .waitingToPlayAtSpecifiedRate
        if shouldLogNetworkStatus(now: ProcessInfo.processInfo.systemUptime, hasAnomaly: hasAnomaly) {
            let observed = String(format: "%.1f", event.observedBitrate / 1_000_000)
            let indicated = String(format: "%.1f", event.indicatedBitrate / 1_000_000)
            let effective = String(format: "%.1f", effectiveIndicatedBitrate(from: event.indicatedBitrate) / 1_000_000)
            let waiting = player.reasonForWaitingToPlay?.rawValue ?? "-"
            let keepUp = item.isPlaybackLikelyToKeepUp
            Logger.info("playback host \(host) observed \(observed)Mbps indicated \(indicated)Mbps effective \(effective)Mbps stalls \(stalls)(+\(stallDelta)) dropped \(dropped)(+\(dropped - lastDroppedFrames)) serverChanges \(event.numberOfServerAddressChanges) tcs \(tcs.rawValue) wait \(waiting) keepUp \(keepUp) buffered \(String(format: "%.1f", buffered))s")
        }
        lastStalls = stalls
        lastDroppedFrames = dropped

        checkStallHealth(stallDelta: stallDelta, buffered: buffered, currentHost: host)
    }

    private func checkWaitingRecovery(player: AVPlayer, now: TimeInterval) -> Bool {
        guard playerDelegate?.playbackTransportMode == .accelerated else { return false }
        guard sessionPolicy.waitingExceeded(isWaiting: player.timeControlStatus == .waitingToPlayAtSpecifiedRate, now: now) else { return false }
        return tryRecoverFromFailure(player: player)
    }

    func handlesPlaybackStall(player: AVPlayer) -> Bool {
        playerVC?.player === player && (playerDelegate?.playbackTransportMode == .accelerated || recoveringPlayer === player)
    }

    func tryRecoverFromFailure(player: AVPlayer) -> Bool {
        guard playerVC?.player === player else { return false }
        if recoveringPlayer === player { return true }
        guard playerDelegate?.playbackTransportMode == .accelerated,
              sessionPolicy.beginDirectRecovery() else { return false }
        recoveringPlayer = player
        playerDelegate?.cancelMediaTransport()
        Logger.warn("[player] accelerated session failed or waited 60s; recovering once with direct transport")
        startLoad(urlInfo: playData.videoPlayURLInfo, playerInfo: playData.playerInfo,
                  maxQuality: lastMaxQuality, streamIndex: lastStreamIndex, isQualitySwitch: true)
        return true
    }

    /// 用户明确暂停（.paused）。卡缓冲/断网时是 .waitingToPlayAtSpecifiedRate，仍应做健康检测。
    private var isUserPaused: Bool {
        playerVC?.player?.timeControlStatus == .paused
    }

    private var isWaitingToPlay: Bool {
        playerVC?.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    /// access log 的 indicated 在起播/loading 时常为 0 或负值；日志里的 effective 用流声明平均带宽兜底。
    private func effectiveIndicatedBitrate(from accessLogIndicated: Double) -> Double {
        if accessLogIndicated > 0 { return accessLogIndicated }
        guard let declared = playerDelegate?.primaryVideoBandwidth, declared > 0 else { return 0 }
        return Double(declared)
    }

    private func bufferedSeconds(of item: AVPlayerItem) -> Double {
        guard let range = item.loadedTimeRanges.first?.timeRangeValue else { return 0 }
        let end = range.start.seconds + range.duration.seconds
        let current = item.currentTime().seconds
        guard end.isFinite, current.isFinite else { return 0 }
        return max(0, end - current)
    }

    /// 只根据真实卡顿触发换源：正在 waiting，或本周期新增了 stall。
    /// 播放流畅时仅 observed < indicated 不触发——indicated 常是峰值，低一些完全正常。
    private func checkStallHealth(stallDelta: Int, buffered: Double, currentHost: String) {
        guard playerDelegate?.playbackTransportMode == .direct else { return }
        guard !isUserPaused, !isEvaluatingHostSwitch else {
            stallUnhealthyStreak = 0
            return
        }
        if let lastSwitch = lastHostSwitchAt, Date().timeIntervalSince(lastSwitch) < hostSwitchCooldown {
            return
        }

        let unhealthy = isWaitingToPlay || stallDelta > 0
        if unhealthy {
            stallUnhealthyStreak += 1
        } else {
            stallUnhealthyStreak = 0
            return
        }
        guard stallUnhealthyStreak >= stallTriggerCount else { return }
        stallUnhealthyStreak = 0

        let requiredMbps = Double(playerDelegate?.primaryVideoBandwidth ?? 0) / 1_000_000
        Logger.info("[cdn] 检测到卡顿 (waiting=\(isWaitingToPlay), stallDelta=\(stallDelta), buffered \(String(format: "%.1f", buffered))s)，重新测速")
        Task { @MainActor [weak self] in
            await self?.evaluateHostSwitch(currentHost: currentHost, requiredMbps: requiredMbps)
        }
    }

    @MainActor
    private func evaluateHostSwitch(currentHost: String, requiredMbps: Double) async {
        guard playerDelegate?.playbackTransportMode == .direct,
              let player = playerVC?.player else { return }
        let generation = loadGeneration
        guard !isEvaluatingHostSwitch else { return }
        guard !isUserPaused else { return }
        let candidates = playerDelegate?.cdnCandidates ?? []
        guard candidates.count > 1 else { return }
        isEvaluatingHostSwitch = true
        defer { isEvaluatingHostSwitch = false }

        Logger.info("[cdn] \(currentHost) 因卡顿重新测速 \(candidates.count) 个候选")
        let results = await CDNDiagnostics.probeAll(urls: candidates)
        guard !Task.isCancelled, loadGeneration == generation, playerVC?.player === player,
              playerDelegate?.playbackTransportMode == .direct else { return }
        // 测速是异步的，期间用户可能已手动暂停；换源会重建 AVPlayer，必须取消
        guard !isUserPaused else {
            Logger.info("[cdn] 用户已暂停，取消 host 切换")
            return
        }
        let ranked = results.filter { $0.mbps != nil }.sorted { ($0.mbps ?? -1) > ($1.mbps ?? -1) }
        guard !ranked.isEmpty else {
            Logger.info("[cdn] 候选测速全部失败，保持 \(currentHost)")
            return
        }

        // 优先更快的非当前节点；若短测速仍显示当前最快，则取第二名做强制尝试
        let alternate = ranked.first(where: { $0.host != currentHost })
        guard let target = alternate, let targetMbps = target.mbps else {
            Logger.info("[cdn] 没有其他可用候选，保持 \(currentHost)")
            return
        }
        if requiredMbps > 0, targetMbps < requiredMbps * 0.5 {
            Logger.info("[cdn] 备选 \(target.host) (\(String(format: "%.1f", targetMbps))Mbps) 远低于流码率，放弃切换")
            return
        }

        let currentMbps = ranked.first(where: { $0.host == currentHost })?.mbps
        let reason: String
        if let currentMbps, targetMbps > currentMbps * 1.3 {
            reason = "测速明显更快"
        } else if let currentMbps, targetMbps >= currentMbps * 0.7 {
            // 短测速乐观且接近时，当前节点已真实卡顿，强制换一个试试
            reason = "测速接近但已卡顿，强制尝试"
        } else if currentMbps == nil {
            reason = "当前节点测速失败"
        } else {
            Logger.info("[cdn] 备选 \(target.host) (\(String(format: "%.1f", targetMbps))Mbps) 明显慢于当前 \(currentHost) (\(String(format: "%.1f", currentMbps!))Mbps)，保持")
            return
        }

        lastHostSwitchAt = Date()
        Logger.info("[cdn] 切换 host: \(currentHost) -> \(target.host) (实测\(String(format: "%.1f", targetMbps))Mbps, \(reason))")
        await switchHost(to: target.host)
    }

    @MainActor
    private func switchHost(to host: String) async {
        guard playerDelegate?.playbackTransportMode == .direct, !isUserPaused else { return }
        do {
            let generation = beginLoadGeneration()
            try await playmedia(urlInfo: playData.videoPlayURLInfo,
                                playerInfo: playData.playerInfo,
                                generation: generation,
                                maxQuality: lastMaxQuality,
                                streamIndex: lastStreamIndex,
                                preferredHost: host,
                                isQualitySwitch: true)
        } catch is CancellationError {
            return
        } catch {
            Logger.warn("[cdn] 切换 host 失败: \(error)")
        }
    }

    func playerDidDismiss(playerVC: AVPlayerViewController) {
        if let player = playerVC.player { reportProgress(player: player) }
    }

    /// 与资源加载器选主视频流的逻辑对齐，取出该流各 CDN host 的代表 URL，供起播轻量测速。
    private func primaryCDNCandidates(from info: VideoPlayURLInfo, maxQuality: Int?, streamIndex: Int?) -> [String] {
        guard let primary = info.dash.preferredVideo(maxQuality: maxQuality, streamIndex: streamIndex) else { return [] }
        var seenHosts = Set<String>()
        return primary.playableURLs.filter { url in
            guard let host = URLComponents(string: url)?.host else { return false }
            return seenHosts.insert(host).inserted
        }
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        if let player = playerVC.player { reportProgress(player: player) }
        if let autoplayBeforeSession, let common = playerVC.parent as? CommonPlayerViewController {
            common.autoPlayWhenReady = autoplayBeforeSession
        }
        invalidatePendingLoad(tearingDown: true)
    }

    private func startLoad(urlInfo: VideoPlayURLInfo,
                           playerInfo: PlayerInfo?,
                           maxQuality: Int? = nil,
                           streamIndex: Int? = nil,
                           isQualitySwitch: Bool = false)
    {
        guard let owner = playerVC else { return }
        let expectedPlayer = owner.player
        let generation = beginLoadGeneration()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.playmedia(urlInfo: urlInfo,
                                         playerInfo: playerInfo,
                                         generation: generation,
                                         maxQuality: maxQuality,
                                         streamIndex: streamIndex,
                                         isQualitySwitch: isQualitySwitch)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      self.loadGeneration == generation,
                      self.playerVC === owner,
                      owner.player === expectedPlayer
                else { return }
                self.recoveringPlayer = nil
                Logger.warn("[player] Failed to prepare media: \(error)")
                self.onLoadFailure?(error.localizedDescription)
            }
        }
    }

    private func beginLoadGeneration() -> Int {
        loadTask?.cancel()
        loadTask = nil
        startTask?.cancel()
        startTask = nil
        sessionPolicy.resetWaiting()
        loadGeneration += 1
        return loadGeneration
    }

    private func invalidatePendingLoad(tearingDown: Bool) {
        loadTask?.cancel()
        loadTask = nil
        loadGeneration += 1
        startTask?.cancel()
        startTask = nil
        pendingStart = nil
        recoveringPlayer = nil
        waitingObservation = nil
        stopNetworkLogging()
        playerDelegate?.cancelMediaTransport()
        playerDelegate = nil
        if tearingDown {
            playerVC = nil
        }
    }

    private func ensureActiveLoad(_ generation: Int) throws -> AVPlayerViewController {
        guard !Task.isCancelled,
              loadGeneration == generation,
              let playerVC
        else {
            throw CancellationError()
        }
        return playerVC
    }

    @MainActor
    private func playmedia(urlInfo: VideoPlayURLInfo,
                           playerInfo: PlayerInfo?,
                           generation: Int,
                           maxQuality: Int? = nil,
                           streamIndex: Int? = nil,
                           preferredHost: String? = nil,
                           isQualitySwitch: Bool = false) async throws
    {
        let owner = try ensureActiveLoad(generation)
        let previousPlayer = owner.player
        lastStalls = 0
        lastDroppedFrames = 0
        lastMaxQuality = maxQuality
        lastStreamIndex = streamIndex
        let prepared = try await loadMedia(urlInfo: urlInfo,
                                          playerInfo: playerInfo,
                                          generation: generation,
                                          maxQuality: maxQuality,
                                          streamIndex: streamIndex,
                                          preferredHost: preferredHost,
                                          isQualitySwitch: isQualitySwitch)
        // The await above may finish after a newer load generation. Validate
        // before retaining its resource-loader delegate or touching the player.
        let playerVC = try ensureActiveLoad(generation)
        guard playerVC === owner, playerVC.player === previousPlayer else { throw CancellationError() }
        let delegate = prepared.delegate
        let asset = prepared.asset

        // AVKit 不允许在同一场全屏播放里反复切换该属性，因此只在首次装配资源时计算一次。
        if !isQualitySwitch {
            playerVC.appliesPreferredDisplayCriteriaAutomatically = shouldApplyContentMatch(delegate: delegate)
        }

        try await prepare(toPlay: asset, generation: generation, delegate: delegate)
    }

    private func loadMedia(urlInfo: VideoPlayURLInfo,
                           playerInfo: PlayerInfo?,
                           generation: Int,
                           maxQuality: Int?,
                           streamIndex: Int?,
                           preferredHost: String?,
                           isQualitySwitch: Bool) async throws -> PreparedPlayerMedia {
        let owner = try ensureActiveLoad(generation)
        let expectedPlayer = owner.player
        do {
            return try await preparedMedia(urlInfo: urlInfo, playerInfo: playerInfo,
                                           generation: generation, expectedPlayer: expectedPlayer,
                                           maxQuality: maxQuality, streamIndex: streamIndex,
                                           preferredHost: preferredHost, isQualitySwitch: isQualitySwitch,
                                           transportMode: sessionPolicy.transportMode)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let playerVC = try ensureActiveLoad(generation)
            guard playerVC === owner, playerVC.player === expectedPlayer else { throw CancellationError() }
            guard sessionPolicy.beginDirectRecovery() else { throw error }
            recoveringPlayer = expectedPlayer
            playerDelegate?.cancelMediaTransport()
            Logger.warn("[player] accelerated preparation failed; retrying once with direct transport: \(error)")
            return try await preparedMedia(urlInfo: urlInfo, playerInfo: playerInfo,
                                           generation: generation, expectedPlayer: expectedPlayer,
                                           maxQuality: maxQuality, streamIndex: streamIndex,
                                           preferredHost: nil, isQualitySwitch: isQualitySwitch,
                                           transportMode: .direct)
        }
    }

    private func preparedMedia(urlInfo: VideoPlayURLInfo,
                               playerInfo: PlayerInfo?,
                               generation: Int,
                               expectedPlayer: AVPlayer?,
                               maxQuality: Int?,
                               streamIndex: Int?,
                               preferredHost: String?,
                               isQualitySwitch: Bool,
                               transportMode: MediaTransportMode) async throws -> PreparedPlayerMedia
    {
        if !sessionPolicy.attemptedDirectRecovery,
           !isQualitySwitch,
           maxQuality == nil,
           streamIndex == nil,
           preferredHost == nil,
           let mediaWarmupManager
        {
            let cached = try await mediaWarmupManager.preparedMedia(for: playInfo)
            let playerVC = try ensureActiveLoad(generation)
            guard playerVC.player === expectedPlayer else { throw CancellationError() }
            if cached.delegate.effectiveTransportMode == transportMode, cached.delegate.isMediaTransportActive {
                return cached
            }
        }

        var resolvedHost = preferredHost
        if transportMode == .direct, resolvedHost == nil {
            let candidates = primaryCDNCandidates(from: urlInfo, maxQuality: maxQuality, streamIndex: streamIndex)
            if let best = await CDNDiagnostics.pickFastestHost(urls: candidates) {
                resolvedHost = best
                Logger.info("[cdn] 起播选用 host: \(best)")
            }
            let playerVC = try ensureActiveLoad(generation)
            guard playerVC.player === expectedPlayer else { throw CancellationError() }
        }

        let prepared = try await PlayerMediaFactory.prepare(aid: playData.aid,
                                                            urlInfo: urlInfo,
                                                            playerInfo: playerInfo,
                                                            maxQuality: maxQuality,
                                                            streamIndex: streamIndex,
                                                            preferredHost: resolvedHost,
                                                            transportMode: transportMode)
        let playerVC = try ensureActiveLoad(generation)
        guard playerVC.player === expectedPlayer else { throw CancellationError() }
        return prepared
    }

    @MainActor
    func switchQuality(to qualityId: Int, streamIndex: Int?) async {
        guard let owner = playerVC, let expectedPlayer = owner.player else { return }
        currentQualityId = qualityId

        // 重新加载视频，使用新的画质
        let generation = beginLoadGeneration()
        do {
            try await playmedia(urlInfo: playData.videoPlayURLInfo,
                                playerInfo: playData.playerInfo,
                                generation: generation,
                                maxQuality: qualityId,
                                streamIndex: streamIndex,
                                isQualitySwitch: true)
        } catch is CancellationError {
            return
        } catch {
            Logger.warn("[quality] Failed to switch quality: \(error)")
            if (try? ensureActiveLoad(generation)) != nil, playerVC === owner,
               owner.player === expectedPlayer, recoveringPlayer != nil {
                recoveringPlayer = nil
                onLoadFailure?(error.localizedDescription)
            }
        }
    }

    private func shouldApplyContentMatch(delegate: BilibiliVideoResourceLoaderDelegate) -> Bool {
        guard Settings.contentMatch else { return false }
        guard Settings.contentMatchOnlyInHDR else { return true }
        return delegate.isHDR == true
    }

    @MainActor
    func prepare(toPlay asset: AVURLAsset, generation: Int, delegate: BilibiliVideoResourceLoaderDelegate) async throws {
        let playerVC = try ensureActiveLoad(generation)
        let previousPlayer = playerVC.player
        if let previousItem = previousPlayer?.currentItem,
           let group = try? await previousItem.asset.loadMediaSelectionGroup(for: .legible) {
            _ = try ensureActiveLoad(generation)
            guard self.playerVC === playerVC, playerVC.player === previousPlayer else { throw CancellationError() }
            subtitlesWereDisabled = previousItem.currentMediaSelection.selectedMediaOption(in: group) == nil
        }
        let playerItem = AVPlayerItem(asset: asset)
        if subtitlesWereDisabled,
           let group = try? await asset.loadMediaSelectionGroup(for: .legible) {
            _ = try ensureActiveLoad(generation)
            guard self.playerVC === playerVC, playerVC.player === previousPlayer else { throw CancellationError() }
            // Explicit selection prevents automatic media criteria from re-enabling subtitles.
            playerItem.select(nil, in: group)
        }

        // 设置 preferredPeakBitRate 为一个很高的值，让 AVPlayer 优先选择高码率流
        // 0 表示无限制，让 AVPlayer 根据网络条件自动选择最高可用码率
        playerItem.preferredPeakBitRate = 0

        // 之前设成 60s 是为了扛 CDN 吞吐抖动，但 BANDWIDTH 声明错误的根因已修复，
        // 实测 CDN 吞吐充裕，不再需要这么激进的预缓冲。60s 在连续快进时的副作用是：
        // 每次 seek 都会立刻为新位置起一大批 60s 的 range 请求，下一个 seek 一来又整体取消重来，
        // 密集 seek 下网络连接层疲于开连接/取消，表现为长时间无响应。降到 15s 大幅减少这种抖动。
        playerItem.preferredForwardBufferDuration = 15
        playerItem.audioTimePitchAlgorithm = previousPlayer?.currentItem?.audioTimePitchAlgorithm ?? .timeDomain

        let player = AVPlayer(playerItem: playerItem)
        player.automaticallyWaitsToMinimizeStalling = minimizeStalling
        player.isMuted = isMuted
        _ = try ensureActiveLoad(generation)
        guard self.playerVC === playerVC, playerVC.player === previousPlayer else { throw CancellationError() }
        let state = playbackState(from: previousPlayer)
        let previousDelegate = playerDelegate
        stopNetworkLogging()
        waitingObservation = nil
        playerDelegate = delegate
        pendingStart = (player, playerItem, generation, state)
        playbackWasRequested = state.shouldResume
        hasInstalledPlayer = true
        recoveringPlayer = nil
        playerVC.player = nil
        _ = try ensureActiveLoad(generation)
        guard self.playerVC === playerVC, playerVC.player == nil else { throw CancellationError() }
        onVideoStreamInstalled?(delegate.primaryVideoStream)
        playerVC.player = player
        if previousDelegate !== delegate { previousDelegate?.cancelMediaTransport() }
        guard loadGeneration == generation, self.playerVC === playerVC, playerVC.player === player else { return }
        onVideoFormatChange?(delegate.videoFormatLabel)
        waitingObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak player] _, change in
            let isWaiting = change.newValue == .waitingToPlayAtSpecifiedRate
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self, weak player] in
                guard let self, let player, self.loadGeneration == generation,
                      self.playerVC?.player === player else { return }
                _ = self.sessionPolicy.waitingExceeded(isWaiting: isWaiting, now: now)
            }
        }
        startNetworkLogging()
    }

    private func playbackState(from player: AVPlayer?) -> PlaybackState {
        if let player {
            if let pendingStart, pendingStart.player === player, pendingStart.item === player.currentItem {
                let state = pendingStart.state
                return PlaybackState(position: state.position, shouldResume: playbackWasRequested, rate: state.rate)
            }
            let seconds = player.currentTime().seconds
            let paused = player.timeControlStatus == .paused && player.currentItem?.status != .failed
            let rate = player.rate > 0 ? player.rate : player.defaultRate
            return PlaybackState(position: seconds.isFinite && seconds >= 0 ? seconds : nil,
                                 shouldResume: !paused && playbackWasRequested,
                                 rate: rate > 0 && rate.isFinite ? rate : 1)
        }
        return PlaybackState(position: hasInstalledPlayer ? nil : playData.playerStartPos.map(Double.init),
                             shouldResume: playbackWasRequested, rate: Settings.mediaPlayerSpeed.value)
    }
}
