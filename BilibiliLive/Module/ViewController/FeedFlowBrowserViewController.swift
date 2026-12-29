//
//  FeedFlowBrowserViewController.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/6.
//

import AVFoundation
import SnapKit
import SwiftUI
import UIKit

class FeedFlowBrowserViewController: UIViewController, BLTabBarContentVCProtocol {
    private let preloadDelayNs: UInt64 = 1_000_000_000
    private let dataSource: FeedFlowDataSource

    private var items = [FeedFlowItem]()
    private var focusedIndex = 0
    private var isLoading = false
    private var previewTask: Task<Void, Never>?
    private var previewTimeoutTask: Task<Void, Never>?
    private var playbackWarmupTask: Task<Void, Never>?
    private var dataLoadTask: Task<Void, Never>?
    private var loadMoreTask: Task<[FeedFlowItem], Error>?
    private var loadGeneration = 0
    private let playContextCache = PlayContextCache()
    private lazy var mediaWarmupManager = PlayerMediaWarmupManager(playContextCache: playContextCache)
    private lazy var sequenceProvider = VideoSequenceProvider(seq: [])
    private var lastPlayedItemIdentity: String?
    private var isPresentingFeedFlow = false
    private var activeReloadToken = ""
    private var lastReloadDate = Date.distantPast

    private var previewController: VideoPlayerViewController?
    private var previewPlayerObservation: NSKeyValueObservation?
    private var progressObserver: (player: AVPlayer, token: Any)?

    private let displayState = FeedFlowDisplayState()
    private var screenHost: UIHostingController<FeedFlowScreen>?
    private var listHasFocus = false
    private var shouldRestoreListFocus = false
    private var scheduledPreviewIdentity: String?
    private let videoQuickActions = VideoQuickActionMenu()

    private let previewHostView: UIView = {
        let view = UIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        return view
    }()

    init(dataSource: FeedFlowDataSource) {
        self.dataSource = dataSource
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        screenHost.map { [$0.view] } ?? super.preferredFocusEnvironments
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        restoresFocusAfterTransition = false
        view.backgroundColor = .black
        setupUI()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleAppWillResignActive),
                                               name: UIApplication.willResignActiveNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleAppDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification,
                                               object: nil)
        sequenceProvider.onNeedMore = { [weak self] in
            await self?.loadMoreItemsIfNeeded(targetCount: self?.dataSource.trailingPrefetchTargetCount ?? 8,
                                              maxSourcePages: self?.dataSource.trailingMaxSourcePages ?? 3)
        }
        reloadData()
    }

    isolated deinit {
        previewPlayerObservation?.invalidate()
        if let progressObserver { progressObserver.player.removeTimeObserver(progressObserver.token) }
        NotificationCenter.default.removeObserver(self)
        previewTask?.cancel()
        previewTimeoutTask?.cancel()
        playbackWarmupTask?.cancel()
        dataLoadTask?.cancel()
        loadMoreTask?.cancel()
        let cache = playContextCache
        let media = mediaWarmupManager
        Task { await media.cancelAll(); await cache.cancelAll() }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        playbackWarmupTask?.cancel()
        playbackWarmupTask = nil
        Task { [mediaWarmupManager, playContextCache] in
            await mediaWarmupManager.cancelAll()
            await playContextCache.cancelAll()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if activeReloadToken != dataSource.reloadToken {
            reloadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        listHasFocus = false
        suspendPreview(cancelWarmups: !isPresentingFeedFlow)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isPresentingFeedFlow = false
        guard !autoReloadIfNeeded() else { return }
        syncSelectionFromSequenceProvider()
        resumePreviewIfNeeded()
    }

    @objc private func handleAppWillResignActive() {
        guard isViewLoaded, view.window != nil else { return }
        suspendPreview(cancelWarmups: true)
    }

    @objc private func handleAppDidBecomeActive() {
        guard isViewLoaded, view.window != nil else { return }
        guard !autoReloadIfNeeded() else { return }
        resumePreviewIfNeeded()
    }

    func reloadData() {
        shouldRestoreListFocus = shouldRestoreListFocus || listHasFocus
        loadGeneration += 1
        let generation = loadGeneration
        dataLoadTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoading = false
        lastReloadDate = Date()
        activeReloadToken = dataSource.reloadToken
        dataSource.reset()
        suspendPreview(cancelWarmups: true)
        items = []
        focusedIndex = 0
        lastPlayedItemIdentity = nil
        configureSequenceProvider(with: [])
        displayState.items = []
        displayState.selectedIdentity = nil
        displayState.message = nil
        displayState.previewHint = dataSource.loadingHintText
        displayState.isLoading = true
        dataLoadTask = Task { [weak self] in
            await self?.refreshFromStart(generation: generation)
        }
    }

    @discardableResult
    private func autoReloadIfNeeded() -> Bool {
        guard let reloadInterval = dataSource.autoReloadInterval else { return false }
        guard Date().timeIntervalSince(lastReloadDate) > reloadInterval else { return false }
        reloadData()
        return true
    }

    @MainActor
    private func loadMoreItemsIfNeeded(targetCount: Int, maxSourcePages: Int) async {
        guard !isLoading else { return }
        let generation = loadGeneration
        let activeIndex = max(focusedIndex, sequenceProvider.currentIndex)
        guard items.count < targetCount || items.count - activeIndex - 1 < dataSource.trailingPrefetchTargetCount else { return }
        isLoading = true
        defer {
            if generation == loadGeneration {
                isLoading = false
                loadMoreTask = nil
            }
        }

        do {
            let task = Task { [dataSource] in
                try await dataSource.loadMoreItems(targetCount: targetCount, maxSourcePages: maxSourcePages)
            }
            loadMoreTask = task
            let appended = try await task.value
            guard !Task.isCancelled, generation == loadGeneration else { return }
            guard !appended.isEmpty else { return }
            appendLoadedItems(appended)
            await playContextCache.trim(keeping: sequenceProvider.neighborItems(radius: 2))
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            displayState.isLoading = false
            displayState.message = dataSource.loadFailureText
            displayState.previewHint = "\(error)"
        }
    }

    private func configureSequenceProvider(with items: [FeedFlowItem]) {
        sequenceProvider = VideoSequenceProvider(seq: items.map(\.playInfo))
        sequenceProvider.onNeedMore = { [weak self] in
            await self?.loadMoreItemsIfNeeded(targetCount: self?.dataSource.trailingPrefetchTargetCount ?? 8,
                                              maxSourcePages: self?.dataSource.trailingMaxSourcePages ?? 3)
        }
    }

    @MainActor
    private func refreshFromStart(generation: Int) async {
        do {
            let refreshedItems = try await dataSource.refreshFromStart(targetCount: dataSource.initialTargetCount,
                                                                       maxSourcePages: dataSource.initialMaxSourcePages)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if refreshedItems.isEmpty {
                guard items.isEmpty else { return }
                restoreEmptyState()
                return
            }
            applyFreshItems(refreshedItems)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if items.isEmpty {
                displayState.isLoading = false
                displayState.message = dataSource.loadFailureText
                displayState.previewHint = "\(error)"
            }
        }
    }

    @MainActor
    private func applyFreshItems(_ refreshedItems: [FeedFlowItem]) {
        items = refreshedItems
        configureSequenceProvider(with: items)
        displayState.isLoading = false
        displayState.message = nil
        displayState.items = items
        syncSelectionFromSequenceProvider()
    }

    @MainActor
    private func restoreEmptyState() {
        displayState.isLoading = false
        displayState.message = dataSource.emptyStateText
        displayState.previewHint = dataSource.emptyHintText
    }

    @MainActor
    private func appendLoadedItems(_ appended: [FeedFlowItem]) {
        guard !appended.isEmpty else { return }
        var seen = Set(items.map(\.identityKey))
        let deduped = appended.filter { seen.insert($0.identityKey).inserted }
        guard !deduped.isEmpty else { return }

        items.append(contentsOf: deduped)
        sequenceProvider.append(deduped.map(\.playInfo))
        displayState.items = items
    }

    private func setupUI() {
        view.addSubview(previewHostView)
        previewHostView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        let contextActions: (String) -> [FeedContextAction] = { [weak self] identity in
            guard let self, self.presentedViewController == nil,
                  let item = self.items.first(where: { $0.identityKey == identity }) else { return [] }
            return self.videoQuickActions.actions(aid: item.aid, from: self)
        }
        let host = UIHostingController(rootView: FeedFlowScreen(
            state: displayState,
            onSelect: { [weak self] in self?.selectItem(identity: $0) },
            contextActions: contextActions,
            onFocus: { [weak self] in self?.focusItem(identity: $0) },
            onItemAppeared: { [weak self] in self?.itemAppeared(identity: $0) },
            onTopTabs: { [weak self] in
                guard let self, self.view.window != nil, self.presentedViewController == nil else { return }
                (self.parent as? SegmentViewController)?.focusTopTabs()
            },
            onMenu: { [weak self] in
                guard let self, self.view.window != nil, self.presentedViewController == nil else { return }
                NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
            },
            onStep: { [weak self] direction in self?.stepPreview(direction: direction) }
        ))
        screenHost = host
        host.safeAreaRegions = []
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.clipsToBounds = false
        view.addSubview(host.view)
        host.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        host.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if displayState.safeAreaInsets != view.safeAreaInsets {
            displayState.safeAreaInsets = view.safeAreaInsets
        }
    }

    private func restorePreviewPlaceholder(animated: Bool) {
        displayState.showsCover = true
        let animations: () -> Void = {
            self.previewController?.view.alpha = 0
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut, animations: animations)
        } else {
            animations()
        }
    }

    private func revealPreviewPlaybackStarted(controller: VideoPlayerViewController) {
        displayState.isLoading = false
        displayState.showsCover = false
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseInOut) {
            controller.view.alpha = 1
        }
    }

    private func schedulePreview(for item: FeedFlowItem) {
        scheduledPreviewIdentity = item.identityKey
        previewTask?.cancel()
        playbackWarmupTask?.cancel()
        Task { [mediaWarmupManager] in
            await mediaWarmupManager.cancelAll()
        }
        removePreviewController()
        restorePreviewPlaceholder(animated: false)
        updatePreviewTexts(with: item)
        displayState.isLoading = true
        displayState.message = nil
        previewTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: preloadDelayNs)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled,
                      self.presentedViewController == nil,
                      self.isViewLoaded,
                      self.view.window != nil
                else { return }
                guard self.items.indices.contains(self.focusedIndex),
                      self.items[self.focusedIndex] == item
                else { return }
                self.installPreviewController(for: item)
            }
            guard !Task.isCancelled else { return }
            let neighboringItems = self.neighborPlayInfos(around: self.focusedIndex)
            for neighbor in neighboringItems {
                guard !Task.isCancelled else { return }
                await playContextCache.preload(playInfo: neighbor, mode: .preview)
            }
            await playContextCache.trim(keeping: neighboringItems + [item.playInfo])
        }
    }

    private func installPreviewController(for item: FeedFlowItem) {
        removePreviewController()
        let controller = VideoPlayerViewController(playInfo: item.playInfo,
                                                   playMode: .preview,
                                                   playContextCache: playContextCache,
                                                   previewMuted: false)
        controller.onLoadFailure = { [weak self, weak controller] _ in
            guard let self, let controller, self.previewController === controller else { return }
            self.previewTimeoutTask?.cancel()
            self.displayState.isLoading = false
            self.displayState.previewHint = "预览加载失败，按确认键可直接进入播放"
            self.displayState.message = self.displayState.previewHint
            self.restorePreviewPlaceholder(animated: false)
        }
        controller.onPlaybackStarted = { [weak self, weak controller] in
            guard let self, let controller, self.previewController === controller else { return }
            self.previewTimeoutTask?.cancel()
            self.revealPreviewPlaybackStarted(controller: controller)
            self.playbackWarmupTask?.cancel()
            self.playbackWarmupTask = Task { [weak self] in
                await self?.warmupPlaybackMedia(for: item)
            }
        }
        controller.onPlaybackEnded = { [weak self, weak controller] in
            guard let self, let controller, self.previewController === controller else { return }
            self.stepPreview(direction: 1)
        }
        addChild(controller)
        controller.view.alpha = 0
        previewHostView.addSubview(controller.view)
        controller.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        controller.didMove(toParent: self)
        controller.view.isUserInteractionEnabled = false
        previewController = controller
        previewPlayerObservation = controller.playerVC.observe(\.player, options: [.initial, .new]) { [weak self, weak controller] playerVC, _ in
            // AVPlayerViewController's player is assigned on the main actor.
            MainActor.assumeIsolated {
                guard let self, let controller, self.previewController === controller else { return }
                self.bindPreviewProgress(to: playerVC.player)
            }
        }
        previewTimeoutTask = Task { [weak self, weak controller] in
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            guard let self, let controller, self.previewController === controller,
                  self.displayState.isLoading else { return }
            self.displayState.isLoading = false
            self.displayState.previewHint = "预览加载超时，按确认键重试播放，或切换其他视频"
            self.displayState.message = self.displayState.previewHint
            self.removePreviewController()
            self.restorePreviewPlaceholder(animated: false)
        }
    }

    private func bindPreviewProgress(to player: AVPlayer?) {
        guard progressObserver?.player !== player else { return }
        if let progressObserver { progressObserver.player.removeTimeObserver(progressObserver.token) }
        progressObserver = nil
        guard let player else { return }
        let token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak player] _ in
            MainActor.assumeIsolated {
                guard let self, let player, self.previewController?.playerVC.player === player else { return }
                self.updatePreviewProgress(player: player)
            }
        }
        progressObserver = (player, token)
    }

    private func updatePreviewProgress(player: AVPlayer) {
        let elapsed = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        guard elapsed.isFinite, duration.isFinite, duration > 0 else { return }
        displayState.playbackProgress = min(1, max(0, elapsed / duration))
    }

    private func removePreviewController() {
        previewPlayerObservation = nil
        bindPreviewProgress(to: nil)
        displayState.playbackProgress = 0
        previewTimeoutTask?.cancel()
        previewTimeoutTask = nil
        previewController?.onPlaybackStarted = nil
        previewController?.onPlaybackEnded = nil
        previewController?.onLoadFailure = nil
        previewController?.stopPlayback()
        previewController?.willMove(toParent: nil)
        previewController?.view.removeFromSuperview()
        previewController?.removeFromParent()
        previewController = nil
    }

    private func suspendPreview(cancelWarmups: Bool = true) {
        scheduledPreviewIdentity = nil
        previewTask?.cancel()
        previewTask = nil
        displayState.isLoading = false
        removePreviewController()
        restorePreviewPlaceholder(animated: false)
        if cancelWarmups {
            playbackWarmupTask?.cancel()
            playbackWarmupTask = nil
            Task { [mediaWarmupManager, playContextCache] in
                await mediaWarmupManager.cancelAll()
                await playContextCache.cancelAll()
            }
        }
    }

    private func updatePreviewTexts(with item: FeedFlowItem) {
        displayState.previewTitle = item.title
        displayState.previewMeta = item.metaText
        displayState.previewHint = item.reasonText?.isEmpty == false
            ? "\(item.reasonText ?? "") · \(dataSource.defaultPreviewHintText)"
            : dataSource.defaultPreviewHintText
        displayState.coverURL = item.coverURL
    }

    private func neighborPlayInfos(around index: Int) -> [PlayInfo] {
        let lower = max(0, index - 1)
        let upper = min(items.count - 1, index + 1)
        guard !items.isEmpty, lower <= upper else { return [] }
        return Array(items[lower...upper]).map(\.playInfo)
    }

    private func prioritizedPlaybackWarmupInfos(for item: FeedFlowItem) -> [PlayInfo] {
        guard let index = items.firstIndex(of: item) else { return [item.playInfo] }
        var warmupInfos = [PlayInfo]()
        warmupInfos.append(items[index].playInfo)
        if items.indices.contains(index + 1) {
            warmupInfos.append(items[index + 1].playInfo)
        }
        if items.indices.contains(index - 1) {
            warmupInfos.append(items[index - 1].playInfo)
        }
        return warmupInfos.uniqued()
    }

    private func warmupPlaybackMedia(for item: FeedFlowItem) async {
        let warmupInfos = prioritizedPlaybackWarmupInfos(for: item)
        await playContextCache.trim(keeping: warmupInfos)
        for info in warmupInfos {
            guard !Task.isCancelled else { return }
            await playContextCache.preload(playInfo: info, mode: .regular)
            guard !Task.isCancelled else { return }
            await mediaWarmupManager.preload(playInfo: info)
        }
    }

    private func resolvedSelectionIndex() -> Int? {
        guard !items.isEmpty else { return nil }
        if let lastPlayedItemIdentity,
           let matchedIndex = items.firstIndex(where: { $0.identityKey == lastPlayedItemIdentity })
        {
            return matchedIndex
        }
        return min(sequenceProvider.currentIndex, items.count - 1)
    }

    private func updateSelectionFromPlayInfo(_ playInfo: PlayInfo) {
        let identityKey = FeedFlowItem.identityKey(for: playInfo)
        lastPlayedItemIdentity = identityKey
        guard let matchedIndex = items.firstIndex(where: { $0.identityKey == identityKey }) else { return }
        focusedIndex = matchedIndex
        sequenceProvider.setCurrentIndex(matchedIndex)
    }

    private func applyReturnedPlaybackSelection(_ playInfo: PlayInfo) {
        updateSelectionFromPlayInfo(playInfo)
        guard isViewLoaded, view.window != nil, presentedViewController == nil else { return }
        syncSelectionFromSequenceProvider()
    }

    private func syncSelectionFromSequenceProvider() {
        guard let targetIndex = resolvedSelectionIndex() else { return }
        focusedIndex = targetIndex
        sequenceProvider.setCurrentIndex(targetIndex)
        displayState.selectedIdentity = items[targetIndex].identityKey
        displayState.scrollRequest += 1
        schedulePreview(for: items[targetIndex])
        // Publishing a first page must not pull focus away from the parent's tabs.
        if shouldRestoreListFocus || listHasFocus {
            requestListFocus()
        }
    }

    func requestListFocus() {
        guard isViewLoaded, view.window != nil, presentedViewController == nil else { return }
        shouldRestoreListFocus = false
        displayState.focusRequest += 1
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    private func selectItem(identity: String) {
        guard presentedViewController == nil,
              let index = items.firstIndex(where: { $0.identityKey == identity }) else { return }
        enterFlow(at: index)
    }

    private func stepPreview(direction: Int) {
        guard let identity = displayState.selectedIdentity,
              let index = items.firstIndex(where: { $0.identityKey == identity }) else { return }
        let generation = loadGeneration
        Task { [weak self] in
            guard let self else { return }
            let target = index + direction
            if target >= items.count {
                await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,
                                            maxSourcePages: dataSource.trailingMaxSourcePages)
            }
            guard loadGeneration == generation, displayState.selectedIdentity == identity, items.indices.contains(target),
                  view.window != nil, presentedViewController == nil else { return }
            focusItem(identity: items[target].identityKey)
            listHasFocus = false
            displayState.scrollRequest += 1
        }
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        if !listHasFocus, let host = screenHost?.view,
           context.previouslyFocusedView?.isDescendant(of: host) == true,
           context.nextFocusedView?.isDescendant(of: host) != true,
           context.focusHeading.contains(.up) || context.focusHeading.contains(.down) {
            stepPreview(direction: context.focusHeading.contains(.up) ? -1 : 1)
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    private func focusItem(identity: String?) {
        listHasFocus = identity != nil
        guard let identity, isViewLoaded, view.window != nil,
              presentedViewController == nil, !isPresentingFeedFlow,
              let index = items.firstIndex(where: { $0.identityKey == identity }) else { return }
        focusedIndex = index
        displayState.selectedIdentity = identity
        sequenceProvider.setCurrentIndex(focusedIndex)
        // Focus restoration/re-rendering of the same row must not restart its dwell timer.
        if scheduledPreviewIdentity != identity {
            schedulePreview(for: items[focusedIndex])
        }
        if items.count - focusedIndex - 1 < dataSource.trailingPrefetchTargetCount {
            Task { [weak self] in
                guard let self else { return }
                await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,
                                            maxSourcePages: dataSource.trailingMaxSourcePages)
            }
        }
    }

    private func itemAppeared(identity: String) {
        guard isViewLoaded, view.window != nil, presentedViewController == nil,
              !isPresentingFeedFlow,
              let index = items.firstIndex(where: { $0.identityKey == identity }),
              index >= items.count - 4 else { return }
        Task { [weak self] in
            guard let self else { return }
            await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,
                                        maxSourcePages: dataSource.trailingMaxSourcePages)
        }
    }

    private func resumePreviewIfNeeded() {
        guard previewController == nil,
              previewTask == nil,
              presentedViewController == nil,
              isViewLoaded,
              view.window != nil,
              !items.isEmpty
        else { return }
        let targetIndex = min(focusedIndex, items.count - 1)
        schedulePreview(for: items[targetIndex])
    }

    private func enterFlow(at index: Int) {
        guard items.indices.contains(index) else { return }
        isPresentingFeedFlow = true
        shouldRestoreListFocus = true
        focusedIndex = index
        sequenceProvider.setCurrentIndex(index)
        lastPlayedItemIdentity = items[index].identityKey
        let startTimeOverride = previewStartTimeForFlowEntry(at: index)
        suspendPreview(cancelWarmups: false)
        let player = VideoPlayerViewController(playInfo: items[index].playInfo,
                                               playMode: .feedFlow,
                                               playContextCache: playContextCache,
                                               mediaWarmupManager: mediaWarmupManager,
                                               startTimeOverride: startTimeOverride)
        player.sequenceProvider = sequenceProvider
        player.onPlayInfoChanged = { [weak self] info in
            MainActor.callSafely {
                self?.updateSelectionFromPlayInfo(info)
            }
        }
        player.onDismissWithPlayInfo = { [weak self] info in
            MainActor.callSafely {
                self?.applyReturnedPlaybackSelection(info)
            }
        }
        present(player, animated: true)
    }

    private func previewStartTimeForFlowEntry(at index: Int) -> Int? {
        guard let previewController,
              items.indices.contains(index),
              FeedFlowItem.identityKey(for: previewController.currentPlayInfo) == items[index].identityKey
        else {
            return nil
        }
        return previewController.currentPlaybackTimeInSeconds()
    }
}
