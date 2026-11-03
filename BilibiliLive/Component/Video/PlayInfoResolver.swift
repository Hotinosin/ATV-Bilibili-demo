//
//  PlayInfoResolver.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/6.
//

import Foundation

enum PlayInfoResolver {
    static func resolve(_ playInfo: PlayInfo) async throws -> PlayInfo {
        if playInfo.isBangumi {
            return try await resolveBangumi(playInfo)
        }
        guard !playInfo.isCidVaild else { return playInfo }
        guard playInfo.aid > 0 else {
            throw ValidationError.argumentInvalid(message: "缺少视频 aid，无法解析播放信息")
        }
        var resolved = playInfo
        resolved.cid = try await WebRequest.requestCid(aid: playInfo.aid)
        return resolved
    }

    private static func resolveBangumi(_ playInfo: PlayInfo) async throws -> PlayInfo {
        var resolved = playInfo
        let info: BangumiInfo
        if let epid = playInfo.epid, epid > 0 {
            info = try await WebRequest.requestBangumiInfo(epid: epid)
        } else if let seasonId = playInfo.seasonId, seasonId > 0 {
            info = try await WebRequest.requestBangumiInfo(seasonID: seasonId)
        } else if playInfo.aid > 0 {
            if !playInfo.isCidVaild {
                resolved.cid = try await WebRequest.requestCid(aid: playInfo.aid)
            }
            return resolved
        } else {
            throw ValidationError.argumentInvalid(message: "缺少番剧标识，无法解析播放信息")
        }

        resolved.seasonId = info.season_id
        resolved.subType = resolved.subType ?? info.type

        let matchedEpisode: BangumiInfo.Episode?
        if let epid = resolved.epid, epid > 0 {
            guard let episode = info.findEpisodeById(epid) else {
                throw ValidationError.argumentInvalid(message: "指定番剧集不存在，无法解析播放信息")
            }
            matchedEpisode = episode
        } else {
            matchedEpisode = info.episodes.first(where: { $0.id == info.user_status?.progress?.last_ep_id }) ?? info.episodes.first
        }

        if let episode = matchedEpisode {
            resolved.epid = episode.id
            resolved.aid = episode.aid
            resolved.cid = episode.cid
            if playInfo.playTimeInSecond == nil,
               let progress = info.user_status?.progress,
               progress.last_ep_id == episode.id,
               progress.last_time > 0 {
                resolved.lastPlayCid = episode.cid
                resolved.playTimeInSecond = progress.last_time
            }
            if resolved.coverURL == nil {
                resolved.coverURL = episode.cover
            }
            if resolved.title?.isEmpty != false {
                let combinedTitle = [episode.title, episode.long_title]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                resolved.title = combinedTitle.isEmpty ? resolved.title : combinedTitle
            }
        }

        return resolved
    }
}
