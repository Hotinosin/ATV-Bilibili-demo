//
//  HistoryViewController.swift
//  BilibiliLive
//
//  Created by whw on 2021/4/15.
//

import Alamofire
import SwiftyJSON
import UIKit

class HistoryViewController: UIViewController {
    let collectionVC = FeedCollectionViewController()
    var didSelectToLastLeft: (() -> Void)?
    private var reloadGeneration = 0
    private var isVisible = false
    private var returnRefreshReady = false
    private var pendingReturnKey: FeedUIKey?

    static func historyUIKey(_ item: AnyDispplayData) -> FeedUIKey {
        guard let history = item.data as? HistoryData else { return .value(item) }
        if let epid = history.bangumi?.ep_id, epid > 0 {
            return .historyEpisode(epid: epid)
        }
        guard history.aid > 0 else { return .value(item) }
        return .historyVideo(aid: history.aid, cid: history.cid.flatMap { $0 > 0 ? $0 : nil })
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionVC.identityProvider = Self.historyUIKey
        collectionVC.showHeader = false
        collectionVC.show(in: self)
        collectionVC.contentInset.top = SegmentViewController.contentTopInset
        collectionVC.didSelectToLastLeft = didSelectToLastLeft
        collectionVC.didSelect = {
            [weak self] in
            self?.goDetail(with: $0 as! HistoryData)
        }
    }

    func goDetail(with history: HistoryData) {
        pendingReturnKey = Self.historyUIKey(AnyDispplayData(data: history))
        returnRefreshReady = false
        let detailVC: VideoDetailViewController
        if let epId = history.bangumi?.ep_id, epId > 0 {
            detailVC = VideoDetailViewController.create(epid: epId)
        } else if let seasonId = history.bangumi?.season?.season_id, seasonId > 0 {
            detailVC = VideoDetailViewController.create(seasonId: seasonId)
        } else {
            detailVC = VideoDetailViewController.create(aid: history.aid, cid: history.cid ?? 0)
        }
        detailVC.setHistoryProgress(history)
        detailVC.present(from: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadData()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        restoreReturnFocusIfReady()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        reloadGeneration += 1
        returnRefreshReady = false
    }

    private func restoreReturnFocusIfReady() {
        // The response and appearance can arrive in either order; consume only a detail return.
        guard isVisible, returnRefreshReady, isViewLoaded, view.window != nil,
              presentedViewController == nil, let key = pendingReturnKey else { return }
        pendingReturnKey = nil
        returnRefreshReady = false
        collectionVC.focusCurrentItem(key: key)
    }
}

extension HistoryViewController: BLTabBarContentVCProtocol {
    func reloadData() {
        reloadGeneration += 1
        let generation = reloadGeneration
        returnRefreshReady = false
        WebRequest.requestHistory { [weak self] datas in
            guard let self, self.reloadGeneration == generation else { return }
            self.collectionVC.displayDatas = datas
            self.returnRefreshReady = true
            self.restoreReturnFocusIfReady()
        }
    }
}
