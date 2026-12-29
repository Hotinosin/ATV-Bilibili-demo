//
//  ToViewViewController.swift
//  BilibiliLive
//
//  Created by Etan Chen on 2021/4/5.
//

import SwiftUI
import UIKit

class ToViewViewController: StandardVideoCollectionViewController<ToViewData> {
    private var mutationTask: Task<Void, Never>?
    private var isMutating = false
    private weak var confirmationAlert: UIAlertController?
    private var cacheRevision = 0
    private var needsRefresh = false
    private var refreshScheduled = false

    isolated deinit { mutationTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(quickToViewDidChange(_:)),
            name: VideoQuickActionMenu.toViewDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(accountDidChange),
            name: AccountManager.didUpdateNotification, object: nil)
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil { refreshInvalidatedCacheIfVisible() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true {
            // The base can cancel a queued refresh before request(page:) is called.
            refreshScheduled = false
        }
    }

    override func autoReloadIfNeed() {
        if needsRefresh { refreshInvalidatedCacheIfVisible() }
        else { super.autoReloadIfNeed() }
    }

    override func autoReloadOnForeground() {
        // An invalidated read is driven by the write/account event or a page revisit, not foregrounding.
        guard !needsRefresh else { return }
        super.autoReloadOnForeground()
    }

    @objc private func quickToViewDidChange(_ notification: Notification) {
        guard let account = notification.object as? VideoActionAccount, account.isCurrent else { return }
        invalidateCache()
    }

    @objc private func accountDidChange() {
        collectionVC.displayDatas = []
        invalidateCache()
    }

    private func invalidateCache() {
        cacheRevision += 1
        needsRefresh = true
        refreshScheduled = false
        refreshInvalidatedCacheIfVisible()
    }

    private func refreshInvalidatedCacheIfVisible() {
        guard needsRefresh, !refreshScheduled, viewIfLoaded?.window != nil else { return }
        refreshScheduled = true
        reloadData()
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.showHeader = true
        updateActionHeader()
        collectionVC.loadViewIfNeeded()
        collectionVC.contentInset.top = SegmentViewController.contentTopInset
        collectionVC.didSelect = { [weak self] record in
            guard let self,
                  let record = record as? ToViewData
            else { return }
            goDetail(with: record)
        }
        collectionVC.contextActions = { [weak self] record in
            guard let record = record as? ToViewData else { return [] }
            return [FeedContextAction(title: String(localized: "移出稍后再看"), role: .destructive) { [weak self] in
                self?.confirmDelete(record)
            }]
        }
    }

    private func updateActionHeader() {
        collectionVC.setHeader(
            HStack {
                Button("清除已看完") { [weak self] in self?.confirmClearWatched() }
                    .disabled(isMutating)
                    .accessibilityIdentifier("toView.clearWatched")
                Spacer()
            }
        )
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func goDetail(with feed: ToViewData) {
        let vc = VideoDetailViewController.create(aid: feed.aid, cid: feed.cid)
        configurePrefetch(for: vc, record: feed)
        vc.present(from: self)
    }

    private func confirmClearWatched() {
        guard !isMutating else { return }
        do {
            let account = try VideoActionAccount.capture()
            let alert = UIAlertController(title: String(localized: "清除已看完"),
                                          message: String(localized: "将从稍后再看中移除所有已看完的视频，此操作无法撤销"),
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "清除"), style: .destructive) { [weak self] _ in
                self?.clearWatched(account: account)
            })
            alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
            confirmationAlert = alert
            present(alert, animated: true)
        } catch { showMutationError(title: String(localized: "清除失败"), error: error) }
    }

    private func clearWatched(account: VideoActionAccount) {
        performMutation(account: account, failureTitle: String(localized: "清除失败")) {
            try await WebRequest.requestClearViewedToView(account: account)
        }
    }

    private func confirmDelete(_ item: ToViewData) {
        guard !isMutating else { return }
        do {
            let account = try VideoActionAccount.capture()
            let alert = UIAlertController(
                title: NSLocalizedString("Confirm Delete", comment: "Delete Alert title"),
                message: NSLocalizedString("Delete this video from your watch later list", comment: "Delete Alert message"),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Delete", comment: "Delete Action"), style: .destructive) { [weak self] _ in
                self?.del(with: item, account: account)
            })
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel Action"), style: .cancel))
            confirmationAlert = alert
            present(alert, animated: true)
        } catch { showMutationError(title: String(localized: "删除失败"), error: error) }
    }

    private func del(with item: ToViewData, account: VideoActionAccount) {
        performMutation(account: account, failureTitle: String(localized: "删除失败")) {
            try await WebRequest.requestRemoveToView(aid: item.aid, account: account)
        }
    }

    private func performMutation(account: VideoActionAccount, failureTitle: String,
                                 operation: @escaping @MainActor () async throws -> Void) {
        guard !isMutating, account.isCurrent else { return }
        isMutating = true
        updateActionHeader()
        mutationTask = Task { [weak self] in
            defer {
                self?.isMutating = false
                self?.mutationTask = nil
                self?.updateActionHeader()
            }
            do {
                try account.requireCurrent()
                try await operation()
                try account.requireCurrent()
                self?.reloadData()
            } catch is CancellationError {
            } catch {
                guard account.isCurrent else { return }
                self?.showMutationError(title: failureTitle, error: error, account: account)
            }
        }
    }

    private func showMutationError(title: String, error: Error, account: VideoActionAccount? = nil) {
        guard account?.isCurrent != false, viewIfLoaded?.window != nil else { return }
        if let confirmationAlert, presentedViewController === confirmationAlert {
            dismiss(animated: true) { [weak self] in
                self?.showMutationError(title: title, error: error, account: account)
            }
            return
        }
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "好"), style: .cancel))
        present(alert, animated: true)
    }

    override func request(page: Int) async throws -> [ToViewData] {
        guard !needsRefresh || viewIfLoaded?.window != nil else {
            refreshScheduled = false
            throw CancellationError()
        }
        let revision = cacheRevision
        let generation = VideoActionAccount.sessionGeneration
        let result: Result<[ToViewData], Error>
        do {
            result = .success(try await WebRequest.requestToView(account: VideoActionAccount.capture()))
        } catch {
            result = .failure(error)
        }
        // Detached cached pages can still have a read in flight when a quick write succeeds.
        guard revision == cacheRevision, !Task.isCancelled,
              generation == VideoActionAccount.sessionGeneration else { throw CancellationError() }
        refreshScheduled = false
        let records = try result.get()
        needsRefresh = false
        return records
    }
}

struct ToViewData: PlayableData, Codable {
    let title: String
    let cid: Int
    let aid: Int
    let owner: VideoOwner
    let pic: URL?
    let pubdate: Int
    let duration: Int
    let stat: Stat?

    var durationString: String {
        let formatter = DateComponentsFormatter()
        if duration >= 3600 {
            formatter.allowedUnits = [.hour, .minute, .second]
        } else {
            formatter.allowedUnits = [.minute, .second]
        }
        formatter.zeroFormattingBehavior = .pad
        formatter.unitsStyle = .positional
        return formatter.string(from: TimeInterval(duration)) ?? ""
    }

    struct Stat: Codable, Hashable {
        let view: Int
        let danmaku: Int
    }

    var ownerName: String {
        return owner.name
    }

    var avatar: URL? {
        if owner.face != nil {
            return URL(string: owner.face!)
        }
        return nil
    }

    var date: String? {
        return DateFormatter.stringFor(timestamp: pubdate)
    }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        if let stat {
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: stat.view == 0 ? "-" : stat.view.numberString()))
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: stat.danmaku == 0 ? "-" : stat.danmaku.numberString()))
        }
        rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: durationString))
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
    }
}
