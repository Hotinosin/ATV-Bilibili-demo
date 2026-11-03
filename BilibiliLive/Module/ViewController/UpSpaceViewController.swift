//
//  UpSpaceViewController.swift
//  BilibiliLive
//

import SwiftUI
import UIKit

class UpSpaceViewController: StandardVideoCollectionViewController<ApiRequest.UpSpaceListData> {
    var mid: Int!
    private var lastAid: Int?
    private let headerState = UpSpaceHeaderState()
    private var followRevision = 0

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.showHeader = true
        collectionVC.setHeader(UpSpaceHeaderView(
            state: headerState,
            onFollow: { [weak self] followed in
                guard let self, let mid, !headerState.followInFlight else { return }
                headerState.followInFlight = true
                followRevision += 1
                WebRequest.follow(mid: mid, follow: followed) { [weak self] result in
                    guard let self, self.mid == mid else { return }
                    self.headerState.followInFlight = false
                    self.followRevision += 1
                    switch result {
                    case .success: self.headerState.followed = followed
                    case let .failure(error): self.headerState.followError = error.localizedDescription
                    }
                }
            },
            onBlock: { [weak self] blocked in self?.setBlocked(blocked) },
            onSort: { [weak self] _ in self?.reloadData() }
        ))
        collectionVC.pageSize = 20
    }

    private func setBlocked(_ blocked: Bool) {
        guard !headerState.blockInFlight, let mid else { return }
        let previous = headerState.blocked
        headerState.blockInFlight = true
        headerState.blocked = blocked
        WebRequest.block(mid: mid, block: blocked) { [weak self] result in
            guard let self else { return }
            headerState.blockInFlight = false
            switch result {
            case .success: reloadData()
            case let .failure(error):
                headerState.blocked = previous
                Logger.warn(error)
            }
        }
    }

    override func request(page: Int) async throws -> [ApiRequest.UpSpaceListData] {
        if page == 1 { lastAid = nil }
        let revision = followRevision
        async let infoTask = WebRequest.requestUpSpaceInfo(mid: mid)
        async let relationTask = WebRequest.requestUpSpaceRelation(mid: mid)
        let (info, relation) = try await (infoTask, relationTask)
        try Task.checkCancellation()
        headerState.name = info.name
        headerState.sign = info.sign
        headerState.avatar = info.avatar(size: 240)
        if revision == followRevision, !headerState.followInFlight {
            headerState.followed = info.is_followed
        }
        headerState.blocked = relation.is_blocked
        collectionVC.overlayMessage = relation.is_blocked ? "无法查看空间内容，请将该用户移除黑名单" : nil
        if relation.is_blocked { return [] }
        let records = try await ApiRequest.requestUpSpaceVideo(mid: mid, lastAid: lastAid,
                                                              order: headerState.sortByPlayCount ? "click" : "pubdate")
        try Task.checkCancellation()
        lastAid = records.last?.aid
        return records
    }
}
