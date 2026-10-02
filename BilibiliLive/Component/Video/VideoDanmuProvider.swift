//
//  VideoDanmuProvider.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/8/19.
//

import Alamofire
import Combine
import Foundation
import SwiftyXMLParser
import UIKit

struct Danmu: Codable, Sendable {
    var text: String
    var time: TimeInterval
    var mode: Int32 = 1
    var fontSize: Int32 = 25
    var color: UInt32 = 16_777_215
    var isUp: Bool = false
    var aiLevel: Int32 = 0

    init(dm: DanmakuElem) {
        text = dm.content
        time = TimeInterval(dm.progress / 1000)
        mode = dm.mode
        fontSize = dm.fontsize
        color = dm.color
        aiLevel = dm.weight
    }

    init(upDm dm: CommandDm) {
        text = dm.content
        time = TimeInterval(dm.progress / 1000)
        isUp = true
    }
}

@MainActor
final class VideoDanmuProvider: DanmuProviderProtocol {
    private var cid: Int!
    private let enableDanmuFilter: Bool
    private let enableDanmuRemoveDup: Bool
    private var generation = 0
    private var loadTasks = [Int: Task<Void, Never>]()

    let observerPlayerTime: Bool = true
    let onSendTextModel = PassthroughSubject<DanmakuTextCellModel, Never>()

    var onShowDanmu: ((DanmakuTextCellModel) -> Void)?

    private var upDanmus = [Danmu]()
    private static let segmentMinCap = 5
    private var segmentDanmus = [Int: [Danmu]](minimumCapacity: segmentMinCap)
    private var segmentStatuses = [Int: Any](minimumCapacity: segmentMinCap)

    private var lastTime: TimeInterval = 0
    private var lastSegmentIdx: Int = 0
    private var retainedSegmentIdx = 1
    private var upDanmuIdx: Int = 0
    private var danmuIdx: Int = 0

    private let segmentDuration = 60 * 6
    private func getSegmentIdx(time: TimeInterval) -> Int { Int(time) / segmentDuration + 1 }

    init(enableDanmuFilter: Bool, enableDanmuRemoveDup: Bool) {
        self.enableDanmuFilter = enableDanmuFilter
        self.enableDanmuRemoveDup = enableDanmuRemoveDup
    }

    func prepareVideo(cid id: Int, startPos: Int) {
        stop()
        cid = id
        upDanmus.removeAll()
        segmentDanmus.removeAll(keepingCapacity: true)
        segmentStatuses.removeAll(keepingCapacity: true)
        lastTime = 0
        lastSegmentIdx = 0
        upDanmuIdx = 0
        danmuIdx = 0

        let segmentIdx = getSegmentIdx(time: TimeInterval(startPos))
        retainedSegmentIdx = segmentIdx
        segmentStatuses[segmentIdx] = true
    }

    func stop() {
        generation += 1
        loadTasks.values.forEach { $0.cancel() }
        loadTasks.removeAll()
        cid = nil
        upDanmus.removeAll()
        segmentDanmus.removeAll()
        segmentStatuses.removeAll()
    }

    isolated deinit { loadTasks.values.forEach { $0.cancel() } }

    func loadInitialDanmu(startPos: Int) async {
        async let view: () = fetchDanmuView()
        async let list: () = fetchDanmuList(getSegmentIdx(time: TimeInterval(startPos)))
        await view
        await list
    }

    @MainActor
    func fetchDanmuView() async {
        guard let requestedCid = cid else { return }
        let requestedGeneration = generation
        var reply: DmWebViewReply
        do {
            reply = try await WebRequest.requestDanmuWebView(cid: requestedCid)
        } catch let err {
            Logger.warn("[dm] cid:\(requestedCid) requestDanmuWebView error: \(err)")
            return
        }

        guard !Task.isCancelled, cid == requestedCid, generation == requestedGeneration else { return }
        var dms = reply.commandDms
            .filter { $0.command == "#UP#" }
            .map { Danmu(upDm: $0) }
        dms.sort { $0.time < $1.time }
        upDanmus = dms

        Logger.debug("[dm] cid:\(cid!) up danmu cnt: \(dms.count)")
    }

    @MainActor
    func fetchDanmuList(_ idx: Int) async {
        guard let requestedCid = cid else { return }
        let requestedGeneration = generation
        var reply: DmSegMobileReply
        do {
            reply = try await WebRequest.requestDanmuList(cid: requestedCid, segmentIdx: idx)
        } catch let err {
            guard !Task.isCancelled, cid == requestedCid, generation == requestedGeneration else { return }
            segmentStatuses[idx] = nil // 等待下次重试
            Logger.warn("[dm] cid:\(cid!) sidx:\(idx) requestDanmuList error: \(err)")
            return
        }

        guard !Task.isCancelled, cid == requestedCid, generation == requestedGeneration, abs(idx - retainedSegmentIdx) <= 1 else { return }
        var dms = reply.elems
            .filter { $0.mode <= 5 }

        if enableDanmuRemoveDup {
            var set = Set<String>()
            dms = dms.filter { set.insert($0.content).inserted }
        }

        if enableDanmuFilter {
            dms = dms.filter {
                VideoDanmuFilter.shared.accept($0.content)
            }
        }

        var models = dms
            .map { Danmu(dm: $0) }
        models.sort { $0.time < $1.time }
        segmentDanmus[idx] = models

        Logger.debug("[dm] cid:\(cid!) sidx:\(idx) danmu cnt: \(dms.count)")
    }

    private let advancedDuration = 30 // 提前x秒加载下段弹幕
    private func fetchMoreDanmuInBackground(time: TimeInterval) {
        func fetchDanmuInBackground(_ idx: Int) {
            segmentStatuses[idx] = true
            let requestedGeneration = generation
            loadTasks[idx] = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled else { return }
                await self.fetchDanmuList(idx)
                guard !Task.isCancelled, self.generation == requestedGeneration else { return }
                self.loadTasks[idx] = nil
            }
            Logger.debug("[dm] cid:\(cid!) time:\(Int(time)) fetching sidx:\(idx)")
        }

        let sidx = getSegmentIdx(time: time)

        if segmentStatuses[sidx].isNil() {
            fetchDanmuInBackground(sidx)
        }

        if sidx > 1, segmentStatuses[sidx - 1].isNil(),
           Int(time) % segmentDuration < advancedDuration
        {
            fetchDanmuInBackground(sidx - 1)
        }

        if segmentStatuses[sidx + 1].isNil(),
           segmentDuration - Int(time) % segmentDuration < advancedDuration
        {
            fetchDanmuInBackground(sidx + 1)
        }
    }

    func playerTimeChange(time: TimeInterval) {
        guard cid != nil, time.isFinite, time >= 0, time < Double(Int.max) else { return }

        let sidx = getSegmentIdx(time: time)
        if retainedSegmentIdx != sidx {
            retainedSegmentIdx = sidx
            let obsolete = loadTasks.keys.filter { abs($0 - sidx) > 1 }
            for idx in obsolete {
                loadTasks.removeValue(forKey: idx)?.cancel()
            }
            segmentDanmus = segmentDanmus.filter { abs($0.key - sidx) <= 1 }
            segmentStatuses = segmentStatuses.filter { abs($0.key - sidx) <= 1 }
        }
        fetchMoreDanmuInBackground(time: time)
        guard let dms = segmentDanmus[sidx] else { return }

        let diff = time - lastTime
        if diff > 5 || diff < 0 {
            danmuIdx = dms.firstIndex(where: { $0.time > time }) ?? dms.count
            upDanmuIdx = upDanmus.firstIndex(where: { $0.time > time }) ?? upDanmus.count
        } else if sidx == lastSegmentIdx + 1 {
            danmuIdx = 0
        }
        lastTime = time
        lastSegmentIdx = sidx

        while upDanmuIdx < upDanmus.count {
            let dm = upDanmus[upDanmuIdx]
            guard dm.time < time else { break }
            upDanmuIdx += 1
            let model = DanmakuTextCellModel(dm: dm)
            onShowDanmu?(model)
            onSendTextModel.send(model)
        }

        while danmuIdx < dms.count {
            let dm = dms[danmuIdx]
            guard dm.time < time else { break }
            danmuIdx += 1
            if dm.aiLevel < Settings.danmuAILevel { continue }
            let model = DanmakuTextCellModel(dm: dm)
            onShowDanmu?(model)
            onSendTextModel.send(model)
        }
    }
}
