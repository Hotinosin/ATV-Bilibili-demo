//
//  PlayerMediaWarmup.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/4.
//

import AVFoundation
import Foundation

final class PreparedPlayerMedia: Sendable {
    let asset: AVURLAsset
    let delegate: BilibiliVideoResourceLoaderDelegate

    init(asset: AVURLAsset, delegate: BilibiliVideoResourceLoaderDelegate) {
        self.asset = asset
        self.delegate = delegate
    }
}

enum PlayerMediaFactory {
    static func prepare(aid: Int,
                        urlInfo: VideoPlayURLInfo,
                        playerInfo: PlayerInfo?,
                        startSeconds: Int? = nil,
                        maxQuality: Int? = nil,
                        streamIndex: Int? = nil,
                        preferredHost: String? = nil,
                        transportMode: MediaTransportMode = .direct) async throws -> PreparedPlayerMedia
    {
        let playURL = URL(string: BilibiliVideoResourceLoaderDelegate.URLs.play)!
        let headers: [String: String] = [
            "User-Agent": Keys.userAgent,
            "Referer": Keys.referer(for: aid),
        ]
        let asset = AVURLAsset(url: playURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let delegate = BilibiliVideoResourceLoaderDelegate(info: urlInfo,
                             subtitles: playerInfo?.subtitle?.subtitles ?? [],
                             aid: aid,
                             maxQuality: maxQuality,
                             streamIndex: streamIndex,
                             preferredHost: preferredHost,
                             transportMode: transportMode)
        guard delegate.httpPort > 0 else {
            throw delegate.startupError ?? "播放代理启动失败：未取得本地监听端口"
        }
        asset.resourceLoader.setDelegate(delegate, queue: DispatchQueue(label: "loader.\(aid).\(UUID().uuidString)"))
        try Task.checkCancellation()
        if let startSeconds { await delegate.prewarmSegments(at: startSeconds) }
        try Task.checkCancellation()
        let playable = try await asset.load(.isPlayable)
        try Task.checkCancellation()
        guard playable else {
            throw "加载资源失败"
        }
        do {
            _ = try await asset.load(.commonMetadata)
        } catch {
            Logger.warn("[player] Failed to preload metadata: \(error)")
        }
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            await delegate.prewarmPrimaryMediaIndexes()
            try Task.checkCancellation()
        } onCancel: {
            delegate.cancelPendingIndexLoads()
        }
        return PreparedPlayerMedia(asset: asset, delegate: delegate)
    }
}

actor PlayerMediaWarmupManager {
    private struct InFlightEntry {
        let token: UUID
        let task: Task<PreparedPlayerMedia, Error>
    }

    private let maxPreparedEntries = 4
    private let playContextCache: PlayContextCache
    private var prepared = [String: PreparedPlayerMedia]()
    private var inFlight = [String: InFlightEntry]()
    private var accessOrder = [String]()
    private var cancellationGeneration = 0
    private var isPreloading = false
    private var preparedAt = [String: Date]()
    private var accountMID = AccountManager.currentToken?.mid
    private var preferredCodec = Settings.videoCodecPreference
    private var disablesAV1 = Settings.disableAV1
    private var qualityLimit = Settings.mediaQuality.qn
    private var audioPreferences = Settings.audioPreferences
    private var multiCDNEnabled = Settings.multiCDNEnabled

    init(playContextCache: PlayContextCache) {
        self.playContextCache = playContextCache
    }

    func preload(playInfo: PlayInfo) async {
        guard !Task.isCancelled, !isPreloading else { return }
        isPreloading = true
        defer { isPreloading = false }
        _ = try? await preparedMedia(for: playInfo, warmSegments: true)
    }

    func preparedMedia(for playInfo: PlayInfo, warmSegments: Bool = false) async throws -> PreparedPlayerMedia {
        if accountMID != AccountManager.currentToken?.mid || preferredCodec != Settings.videoCodecPreference || disablesAV1 != Settings.disableAV1 ||
            qualityLimit != Settings.mediaQuality.qn || audioPreferences != Settings.audioPreferences ||
            multiCDNEnabled != Settings.multiCDNEnabled {
            cancelAll()
            accountMID = AccountManager.currentToken?.mid
            preferredCodec = Settings.videoCodecPreference
            disablesAV1 = Settings.disableAV1
            qualityLimit = Settings.mediaQuality.qn
            audioPreferences = Settings.audioPreferences
            multiCDNEnabled = Settings.multiCDNEnabled
        }
        let transportMode: MediaTransportMode = multiCDNEnabled ? .accelerated : .direct
        let generation = cancellationGeneration
        let resolvedPlayInfo = try await PlayInfoResolver.resolve(playInfo)
        try Task.checkCancellation()
        guard cancellationGeneration == generation else { throw CancellationError() }
        let key = resolvedPlayInfo.sequenceKey + ".resume.\(resolvedPlayInfo.playTimeInSecond ?? -1).transport.\(transportMode)"
        while true {
            try Task.checkCancellation()
            guard cancellationGeneration == generation else { throw CancellationError() }
            if let date = preparedAt[key], Date().timeIntervalSince(date) >= 60 {
                removePrepared(key)
            }
            if let cached = prepared[key], cached.delegate.isMediaTransportActive {
                if warmSegments { touch(key) } else { removePrepared(key) }
                return cached
            }
            removePrepared(key)
            let entry: InFlightEntry
            if let pending = inFlight[key] {
                entry = pending
            } else {
                let task = Task<PreparedPlayerMedia, Error> {
                    try Task.checkCancellation()
                    let snapshot = try await playContextCache.context(for: resolvedPlayInfo, mode: .regular)
                    try Task.checkCancellation()
                    return try await PlayerMediaFactory.prepare(
                        aid: resolvedPlayInfo.aid,
                        urlInfo: snapshot.videoPlayURLInfo,
                        playerInfo: snapshot.playerInfo,
                        startSeconds: nil,
                        transportMode: transportMode
                    )
                }
                entry = InFlightEntry(token: UUID(), task: task)
                inFlight[key] = entry
            }

            // Another foreground waiter may have claimed this task's result already.
            guard let media = try await resolve(entry, for: key, generation: generation, claim: !warmSegments) else { continue }
            if warmSegments {
                let snapshot = try await playContextCache.context(for: resolvedPlayInfo, mode: .regular)
                try Task.checkCancellation()
                guard cancellationGeneration == generation else { throw CancellationError() }
                let seconds = resolvedPlayInfo.lastPlayCid == resolvedPlayInfo.cid && resolvedPlayInfo.playTimeInSecond != nil
                    ? resolvedPlayInfo.playTimeInSecond ?? 0
                    : (snapshot.playerInfo?.last_play_cid == resolvedPlayInfo.cid ? snapshot.playerInfo?.playTimeInSecond ?? 0 : 0)
                // Publish playable media first so foreground playback never waits for segment warming.
                await media.delegate.prewarmSegments(at: seconds)
            }
            return media
        }
    }

    private func resolve(_ entry: InFlightEntry, for key: String, generation: Int, claim: Bool) async throws -> PreparedPlayerMedia? {
        do {
            let media = try await entry.task.value
            guard cancellationGeneration == generation else { throw CancellationError() }
            if inFlight[key]?.token == entry.token {
                guard media.delegate.isMediaTransportActive else { throw CancellationError() }
                inFlight[key] = nil
                prepared[key] = media
                preparedAt[key] = Date()
                touch(key)
                trimToCapacity()
            }
            try Task.checkCancellation()
            // Preloading may warm a claimed resource, but must never publish it again.
            if !claim { return media }
            guard let cached = prepared[key], cached.delegate.isMediaTransportActive else { return nil }
            removePrepared(key)
            return cached
        } catch {
            if inFlight[key]?.token == entry.token {
                inFlight[key] = nil
            }
            throw error
        }
    }

    func cancelAll() {
        cancellationGeneration += 1
        inFlight.values.forEach { $0.task.cancel() }
        inFlight.removeAll()
        prepared.removeAll()
        preparedAt.removeAll()
        accessOrder.removeAll()
    }

    private func touch(_ key: String) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func removePrepared(_ key: String) {
        prepared[key] = nil
        preparedAt[key] = nil
        accessOrder.removeAll { $0 == key }
    }

    private func trimToCapacity() {
        while prepared.count > maxPreparedEntries, let key = accessOrder.first {
            removePrepared(key)
        }
    }
}
