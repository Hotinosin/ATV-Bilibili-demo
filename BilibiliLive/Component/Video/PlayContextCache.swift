//
//  PlayContextCache.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/4.
//

import Foundation

struct PlayContextKey: Hashable, Sendable {
    let aid: Int
    let cid: Int
    let epid: Int
    let seasonId: Int
}

struct PlayContextSnapshot: Sendable {
    let cid: Int
    let playerInfo: PlayerInfo?
    let videoPlayURLInfo: VideoPlayURLInfo
    var detail: VideoDetail?
}

enum PlayContextMode: String, Hashable, Sendable {
    case preview
    case regular

    var includeDetail: Bool {
        switch self {
        case .preview:
            return false
        case .regular:
            return true
        }
    }

    var requestOptions: PlayURLRequestOptions {
        switch self {
        case .preview:
            return .featuredPreview
        case .regular:
            return .regular
        }
    }
}

private struct PlayContextEntryKey: Hashable, Sendable {
    let contextKey: PlayContextKey
    let mode: PlayContextMode
}

actor PlayContextCache {
    private struct InFlightEntry {
        let token: UUID
        let task: Task<PlayContextSnapshot, Error>
    }

    private let maxEntries = 12
    private let recentEntriesToKeep = 4
    private var entries = [PlayContextEntryKey: PlayContextSnapshot]()
    private var inFlightTasks = [PlayContextEntryKey: InFlightEntry]()
    private var accessOrder = [PlayContextEntryKey]()
    private var isPreloading = false
    private var expiresAt = [PlayContextEntryKey: Date]()
    private var details = [Int: (VideoDetail, Date)]()
    private var detailTasks = [Int: (UUID, Task<VideoDetail, Error>)]()
    private var playerInfos = [String: (PlayerInfo, Date)]()
    private var playerInfoTasks = [String: (UUID, Task<PlayerInfo, Error>)]()
    private var accountMID = AccountManager.currentToken?.mid
    private var preferredCodec = Settings.videoCodecPreference
    private var disablesAV1 = Settings.disableAV1
    private var generation = 0

    func cancelAll() {
        generation += 1
        inFlightTasks.values.forEach { $0.task.cancel() }
        detailTasks.values.forEach { $0.1.cancel() }
        playerInfoTasks.values.forEach { $0.1.cancel() }
        inFlightTasks.removeAll()
        detailTasks.removeAll()
        playerInfoTasks.removeAll()
        playerInfos.removeAll()
        entries.removeAll()
        details.removeAll()
        expiresAt.removeAll()
        accessOrder.removeAll()
    }

    private func validateSession() {
        let mid = AccountManager.currentToken?.mid
        let codec = Settings.videoCodecPreference
        if mid != accountMID || codec != preferredCodec || disablesAV1 != Settings.disableAV1 {
            cancelAll()
            accountMID = mid
            preferredCodec = codec
            disablesAV1 = Settings.disableAV1
        }
    }

    func detail(aid: Int) async throws -> VideoDetail {
        validateSession()
        try Task.checkCancellation()
        let version = generation
        if let (detail, expiry) = details[aid], expiry > Date() { return detail }
        details[aid] = nil
        let token: UUID
        let task: Task<VideoDetail, Error>
        if let pending = detailTasks[aid] {
            (token, task) = pending
        } else {
            token = UUID()
            task = Task { try await WebRequest.requestDetailVideo(aid: aid) }
            detailTasks[aid] = (token, task)
        }
        do {
            let result = try await task.value
            validateSession()
            guard version == generation else { throw CancellationError() }
            if detailTasks[aid]?.0 == token {
                detailTasks[aid] = nil
                if details.count >= maxEntries { details.removeAll() }
                details[aid] = (result, Date().addingTimeInterval(60))
            }
            try Task.checkCancellation()
            return result
        } catch {
            if detailTasks[aid]?.0 == token { detailTasks[aid] = nil }
            throw error
        }
    }

    func playerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
        validateSession()
        try Task.checkCancellation()
        let version = generation
        let key = "\(aid).\(cid)"
        if let (info, expiry) = playerInfos[key], expiry > Date() { return info }
        playerInfos[key] = nil
        let token: UUID
        let task: Task<PlayerInfo, Error>
        if let pending = playerInfoTasks[key] {
            (token, task) = pending
        } else {
            token = UUID()
            task = Task { try await WebRequest.requestPlayerInfo(aid: aid, cid: cid) }
            playerInfoTasks[key] = (token, task)
        }
        do {
            let result = try await task.value
            validateSession()
            guard version == generation else { throw CancellationError() }
            if playerInfoTasks[key]?.0 == token {
                playerInfoTasks[key] = nil
                if playerInfos.count >= maxEntries { playerInfos.removeAll() }
                playerInfos[key] = (result, Date().addingTimeInterval(60))
            }
            try Task.checkCancellation()
            return result
        } catch {
            if playerInfoTasks[key]?.0 == token { playerInfoTasks[key] = nil }
            throw error
        }
    }

    func preload(playInfo: PlayInfo, mode: PlayContextMode) async {
        guard !Task.isCancelled, !isPreloading else { return }
        isPreloading = true
        defer { isPreloading = false }
        _ = try? await context(for: playInfo, mode: mode)
    }

    func context(for playInfo: PlayInfo, mode: PlayContextMode) async throws -> PlayContextSnapshot {
        validateSession()
        try Task.checkCancellation()
        let version = generation
        let resolvedPlayInfo = try await PlayInfoResolver.resolve(playInfo)
        try Task.checkCancellation()
        guard version == generation else { throw CancellationError() }
        let entryKey = PlayContextEntryKey(contextKey: resolvedPlayInfo.contextKey, mode: mode)
        if let expiry = expiresAt[entryKey], expiry <= Date() {
            entries[entryKey] = nil
            expiresAt[entryKey] = nil
        }

        if var cached = entries[entryKey] {
            touch(entryKey)
            if mode.includeDetail, cached.detail == nil {
                cached.detail = try? await detail(aid: resolvedPlayInfo.aid)
                guard version == generation, !Task.isCancelled else { throw CancellationError() }
                entries[entryKey] = cached
            }
            return cached
        }

        if let entry = inFlightTasks[entryKey] {
            var snapshot = try await entry.task.value
            guard version == generation, !Task.isCancelled else { throw CancellationError() }
            touch(entryKey)
            if mode.includeDetail, snapshot.detail == nil {
                snapshot.detail = try? await detail(aid: resolvedPlayInfo.aid)
                guard version == generation, !Task.isCancelled else { throw CancellationError() }
                entries[entryKey] = snapshot
            }
            return snapshot
        }

        let token = UUID()
        let task = Task<PlayContextSnapshot, Error> {
            try Task.checkCancellation()
            async let playerInfoReq = try? self.playerInfo(aid: resolvedPlayInfo.aid, cid: resolvedPlayInfo.cid ?? 0)
            async let detailReq = mode.includeDetail ? (try? self.detail(aid: resolvedPlayInfo.aid)) : nil

            let playURLInfo: VideoPlayURLInfo
            if resolvedPlayInfo.isBangumi {
                playURLInfo = try await WebRequest.requestPcgPlayUrl(aid: resolvedPlayInfo.aid,
                                                                     cid: resolvedPlayInfo.cid ?? 0,
                                                                     options: mode.requestOptions)
            } else {
                playURLInfo = try await WebRequest.requestPlayUrl(aid: resolvedPlayInfo.aid,
                                                                  cid: resolvedPlayInfo.cid ?? 0,
                                                                  options: mode.requestOptions)
            }
            try Task.checkCancellation()

            return PlayContextSnapshot(cid: resolvedPlayInfo.cid ?? 0,
                                       playerInfo: await playerInfoReq,
                                       videoPlayURLInfo: playURLInfo,
                                       detail: await detailReq)
        }

        let entry = InFlightEntry(token: token, task: task)
        inFlightTasks[entryKey] = entry
        return try await resolve(entry, for: entryKey)
    }

    func trim(keeping playInfos: [PlayInfo]) {
        let baseKeysToKeep = Set(playInfos.compactMap { info -> PlayContextKey? in
            guard let cid = info.cid, cid > 0 else { return nil }
            return PlayContextKey(aid: info.aid,
                                  cid: cid,
                                  epid: info.epid ?? 0,
                                  seasonId: info.seasonId ?? 0)
        })
        let recentKeys = Array(accessOrder.reversed().prefix(recentEntriesToKeep))
        let entryKeysToKeep = Set((Array(entries.keys) + Array(inFlightTasks.keys)).filter {
            baseKeysToKeep.contains($0.contextKey)
        } + recentKeys)
        for key in inFlightTasks.keys.filter({ !entryKeysToKeep.contains($0) }) {
            inFlightTasks[key]?.task.cancel()
            inFlightTasks[key] = nil
        }
        entries = entries.filter { entryKeysToKeep.contains($0.key) }
        expiresAt = expiresAt.filter { entryKeysToKeep.contains($0.key) }
        accessOrder.removeAll { !entryKeysToKeep.contains($0) }
    }

    private func resolve(_ entry: InFlightEntry, for key: PlayContextEntryKey) async throws -> PlayContextSnapshot {
        do {
            let snapshot = try await entry.task.value
            guard inFlightTasks[key]?.token == entry.token else {
                throw CancellationError()
            }
            inFlightTasks[key] = nil
            entries[key] = snapshot
            expiresAt[key] = Date().addingTimeInterval(60)
            touch(key)
            trimToMaxEntryCount()
            return snapshot
        } catch {
            if inFlightTasks[key]?.token == entry.token {
                inFlightTasks[key] = nil
            }
            throw error
        }
    }

    private func touch(_ key: PlayContextEntryKey) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func trimToMaxEntryCount() {
        guard entries.count > maxEntries else { return }
        var removableKeys = accessOrder
        while entries.count > maxEntries, let key = removableKeys.first {
            removableKeys.removeFirst()
            accessOrder.removeAll { $0 == key }
            entries[key] = nil
            expiresAt[key] = nil
        }
    }
}
