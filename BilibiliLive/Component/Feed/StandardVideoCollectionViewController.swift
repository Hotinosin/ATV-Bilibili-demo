//
//  StandardVideoCollectionViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/5.
//

import UIKit

protocol PlayableData: DisplayData {
    var aid: Int { get }
    var cid: Int { get }
}

class StandardVideoCollectionViewController<T: PlayableData>: UIViewController, BLTabBarContentVCProtocol {
    let focusToMenuView = FocusToMenuView()
    let collectionVC = FeedCollectionViewController()
    var lastReloadDate = Date()
    var reloadInterval = FeedRefreshPolicy.defaultInterval
    var reloading = false
    private var reloadRequested = false
    private var reloadVersion = 0
    private var page = 0
    private var refreshTask: Task<Void, Never>?
    private var paginationTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchIdentity: String?
    private let videoQuickActions = VideoQuickActionMenu()
    private var prefetchCache = PlayContextCache()
    private lazy var prefetchMedia = PlayerMediaWarmupManager(playContextCache: prefetchCache)

    var hasPendingRefresh: Bool {
        reloadRequested || refreshTask?.isCancelled == false
    }

    var backMenuAction: (() -> Void)?
    var didUpdateFocus: (() -> Void)?
    var didSelectToLastLeft: (() -> Void)?
    var isShowTopCover: (() -> Bool)?
    var isNeedFocusToMenu: (() -> Bool)?

    isolated deinit {
        refreshTask?.cancel()
        paginationTask?.cancel()
        prefetchTask?.cancel()
        let cache = prefetchCache
        let media = prefetchMedia
        Task { await media.cancelAll(); await cache.cancelAll() }
        print("🧹 StandardVideoCollectionViewController deinitialized")
    }
    
    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        return [collectionVC]
    }

    override func viewDidLoad() {
        collectionVC.isShowTopCover = isShowTopCover

        super.viewDidLoad()
        setupCollectionView()
        collectionVC.show(in: self)
        collectionVC.isToToped = {[weak self] isToped in
            self?.focusToMenuView.isUserInteractionEnabled = !isToped
        }
        
        reloadData()
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)

        collectionVC.backMenuAction = backMenuAction
        collectionVC.didUpdateFocus = didUpdateFocus
        collectionVC.didSelectToLastLeft = didSelectToLastLeft
        
        BLAfter(afterTime: 5) { [weak self] in
            guard let self else { return }
            if self.isNeedFocusToMenu?() ?? false{
                self.focusToMenuView.alpha = 1
                self.view.addSubview(self.focusToMenuView)
                self.focusToMenuView.snp.makeConstraints { make in
                    make.left.equalToSuperview().offset(33)
                    make.top.bottom.equalToSuperview()
                    make.width.equalTo(1)
                }
            }
            
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        autoReloadIfNeed()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentedViewController == nil { clearPrefetch() }
        guard isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true else { return }
        reloadVersion += 1
        reloadRequested = false
        refreshTask?.cancel()
        paginationTask?.cancel()
        paginationTask = nil
        collectionVC.finishLoading()
    }

    func setupCollectionView() {
        collectionVC.onFocusedData = { [weak self] data in
            guard let self, let record = data as? T, record.aid > 0,
                  self.presentedViewController == nil else { return }
            let identity = "\(record.aid).\(record.cid)"
            guard identity != self.prefetchIdentity else { return }
            self.prefetchTask?.cancel()
            self.prefetchIdentity = identity
            let cache = self.prefetchCache
            let info = PlayInfo(aid: record.aid, cid: record.cid, title: record.title,
                                ownerName: record.ownerName, coverURL: record.pic)
            self.prefetchTask = Task {
                do {
                    try Task.checkCancellation()
                    await cache.trim(keeping: [info])
                    try await Task.sleep(for: .milliseconds(750))
                    try Task.checkCancellation()
                    await cache.preload(playInfo: info, mode: .regular)
                } catch { }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(clearPrefetch),
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(clearPrefetch),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(clearPrefetch),
            name: AccountManager.didUpdateNotification, object: nil)
        collectionVC.pageSize = 20
        collectionVC.didSelect = {
            [weak self] in
            self?.goDetail(with: $0 as! T)
        }
        collectionVC.loadMore = {
            [weak self] in
            self?.loadMore()
        }
        // Keep this allowlist local to the shared adapter; personal/live/season lists retain their actions.
        if self is MobileRecommendViewController || self is WebRecommendViewController ||
            self is HotViewController || self is RankingVideoContentViewController {
            collectionVC.contextActions = { [weak self] record in
                guard let self, let record = record as? T else { return [] }
                return self.videoQuickActions.actions(aid: record.aid, from: self)
            }
        }
    }

    func supportPullToLoad() -> Bool {
        return true
    }

    func request(page: Int) async throws -> [T] {
        return [T]()
    }

    func goDetail(with record: T) {
        let detailVC = VideoDetailViewController.create(aid: record.aid, cid: record.cid, coverURL: record.pic)
        detailVC.playbackSourceFrame = collectionVC.selectedThumbnailFrame
        configurePrefetch(for: detailVC, record: record)
        detailVC.present(from: self)
    }

    func configurePrefetch(for detailVC: VideoDetailViewController, record: T) {
        detailVC.configurePrefetch(cache: prefetchCache, media: prefetchMedia,
                                   title: record.title, ownerName: record.ownerName)
    }

    @objc private func clearPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchIdentity = nil
        let cache = prefetchCache
        let media = prefetchMedia
        // Detach preparation owned by an open detail/player instead of invalidating its active load.
        prefetchCache = PlayContextCache()
        prefetchMedia = PlayerMediaWarmupManager(playContextCache: prefetchCache)
        guard presentedViewController == nil else { return }
        Task { await media.cancelAll(); await cache.cancelAll() }
    }

    func reloadData() {
        clearPrefetch()
        reloadVersion += 1
        paginationTask?.cancel()
        paginationTask = nil
        collectionVC.finishLoading()
        if refreshTask != nil {
            reloadRequested = true
            refreshTask?.cancel()
            return
        }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await reallyReloadData()
            if !Task.isCancelled { reloadOtherRequest() }
        }
    }

    func reloadOtherRequest() {
    }

    func applyReloadedData(_ records: [T]) {
        collectionVC.appendData(displayData: records, replacing: true)
    }

    func reallyReloadData() async {
        if reloading {
            reloadRequested = true
            return
        }
        reloading = true
        let version = reloadVersion
        let accountGeneration = VideoActionAccount.sessionGeneration
        defer {
            reloading = false
            refreshTask = nil
            if reloadRequested {
                reloadRequested = false
                reloadData()
            }
        }
        do {
            try Task.checkCancellation()
            let res = try await request(page: 1)
            guard !Task.isCancelled, version == reloadVersion,
                  accountGeneration == VideoActionAccount.sessionGeneration else { return }
            lastReloadDate = Date()
            page = 1
            // Applying a short first page can synchronously request the next page.
            reloading = false
            applyReloadedData(res)
        } catch is CancellationError {
        } catch let err {
            guard !Task.isCancelled, version == reloadVersion,
                  accountGeneration == VideoActionAccount.sessionGeneration else { return }
            let alert = UIAlertController(title: "Error", message: "\(err)", preferredStyle: .alert)
            alert.addAction(.init(title: "Ok", style: .cancel))
            present(alert, animated: true)
        }
    }

    // MARK: - Private

    private func loadMore() {
        guard supportPullToLoad(), !reloading, paginationTask == nil else {
            collectionVC.finishLoading()
            return
        }
        let version = reloadVersion
        let accountGeneration = VideoActionAccount.sessionGeneration
        let nextPage = page + 1
        paginationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await request(page: nextPage)
                guard !Task.isCancelled, version == reloadVersion,
                      accountGeneration == VideoActionAccount.sessionGeneration else {
                    if version == reloadVersion {
                        paginationTask = nil
                        collectionVC.finishLoading()
                    }
                    return
                }
                page = nextPage
                paginationTask = nil
                collectionVC.appendData(displayData: res)
            } catch {
                guard version == reloadVersion else { return }
                paginationTask = nil
                collectionVC.finishLoading()
                guard !Task.isCancelled, accountGeneration == VideoActionAccount.sessionGeneration else { return }
                Logger.warn(error)
            }
        }
    }

    func autoReloadIfNeed() {
        guard isViewLoaded, view.window != nil else { return }
        guard Date().timeIntervalSince(lastReloadDate) > reloadInterval else { return }
        guard refreshTask == nil else { return }
        reloadData()
    }

    func autoReloadOnForeground() {
        autoReloadIfNeed()
    }

    @objc private func didBecomeActive() {
        autoReloadOnForeground()
    }
}
