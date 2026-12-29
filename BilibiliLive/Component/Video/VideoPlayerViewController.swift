//
//  VideoPlayerViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/23.
//  ## [2026-12-30]
//  - Switch full-screen immersive videos on a single directional press.
//

import AVKit
import Combine
import Kingfisher
import UIKit

struct PlayInfo: Hashable, Sendable {
    var aid: Int
    var cid: Int? = 0
    var epid: Int? = 0 // 港澳台解锁需要
    var seasonId: Int? = 0 // 番剧 season_id
    var ctime: Int? = 0
    var subType: Int? = nil // 0: 普通视频 1：番剧 2：电影 3：纪录片 4：国创 5：电视剧 7：综艺
    var lastPlayCid: Int?
    var playTimeInSecond: Int?
    var title: String?
    var ownerName: String?
    var coverURL: URL?

    var isCidVaild: Bool {
        return cid ?? 0 > 0
    }

    var isBangumi: Bool {
        return epid ?? 0 > 0 || seasonId ?? 0 > 0
    }

    var sequenceKey: String {
        "\(aid)-\(cid ?? 0)-\(epid ?? 0)-\(seasonId ?? 0)"
    }

    var contentIdentity: String {
        if let epid, epid > 0 { return "epid-\(epid)" }
        if let seasonId, seasonId > 0 { return "season-\(seasonId)" }
        return "aid-\(aid)"
    }

    var contextKey: PlayContextKey {
        PlayContextKey(aid: aid,
                       cid: cid ?? 0,
                       epid: epid ?? 0,
                       seasonId: seasonId ?? 0)
    }
}

enum VideoPlayerMode {
    case regular
    case preview
    case feedFlow
}

@MainActor
final class VideoSequenceProvider {
    private(set) var playSeq: [PlayInfo]
    private(set) var currentIndex: Int
    private(set) var temporaryOverrides = [PlayInfo]()
    private let preloadThreshold: Int
    var onNeedMore: (() async -> Void)?

    init(seq: [PlayInfo], currentIndex: Int = 0, preloadThreshold: Int = 8) {
        playSeq = seq.uniqued()
        self.currentIndex = max(0, min(currentIndex, max(playSeq.count - 1, 0)))
        self.preloadThreshold = preloadThreshold
    }

    var count: Int {
        playSeq.count
    }

    var hasPrevious: Bool {
        currentIndex > 0
    }

    var hasNext: Bool {
        currentIndex + 1 < playSeq.count
    }

    func current() -> PlayInfo? {
        if let temporary = temporaryOverrides.last {
            return temporary
        }
        guard playSeq.indices.contains(currentIndex) else { return nil }
        return playSeq[currentIndex]
    }

    func setCurrentIndex(_ index: Int) {
        guard playSeq.indices.contains(index) else { return }
        clearTemporaryOverrides()
        currentIndex = index
    }

    func reset() {
        clearTemporaryOverrides()
        currentIndex = 0
    }

    func append(_ seq: [PlayInfo]) {
        var existing = Set(playSeq.map(\.sequenceKey))
        let newItems = seq.filter { existing.insert($0.sequenceKey).inserted }
        playSeq.append(contentsOf: newItems)
    }

    func peekPrevious() -> PlayInfo? {
        guard hasPrevious else { return nil }
        return playSeq[currentIndex - 1]
    }

    func peekNext() -> PlayInfo? {
        guard hasNext else { return nil }
        return playSeq[currentIndex + 1]
    }

    func neighborItems(radius: Int) -> [PlayInfo] {
        guard !playSeq.isEmpty else { return temporaryOverrides.uniqued() }
        let lower = max(0, currentIndex - radius)
        let upper = min(playSeq.count - 1, currentIndex + radius)
        return ([current()].compactMap { $0 } + Array(playSeq[lower...upper])).uniqued()
    }

    func pushTemporary(_ playInfo: PlayInfo) {
        temporaryOverrides.append(playInfo)
    }

    func clearTemporaryOverrides() {
        temporaryOverrides.removeAll()
    }

    func movePrevious() -> PlayInfo? {
        guard hasPrevious else { return nil }
        clearTemporaryOverrides()
        currentIndex -= 1
        return playSeq[currentIndex]
    }

    func moveNext() async -> PlayInfo? {
        await prefetchMoreIfNeeded()
        guard !Task.isCancelled, hasNext else { return nil }
        clearTemporaryOverrides()
        currentIndex += 1
        return playSeq[currentIndex]
    }

    func prefetchMoreIfNeeded() async {
        guard count - currentIndex - 1 < preloadThreshold else { return }
        await onNeedMore?()
    }
}

class VideoPlayerViewController: CommonPlayerViewController {

    var data: VideoDetail?
    var initialCoverImage: UIImage?
    var entranceLoadingHost: PlayerLoadingHost?

    func adoptEntranceLoading() {
        entranceLoadingHost?.attach(to: self)
        entranceLoadingHost = nil
        finishPendingSeekRecovery()
        observePlaybackStartup()
    }
    var sequenceProvider: VideoSequenceProvider?
    var onLoadFailure: ((String) -> Void)?
    var onPlaybackStarted: (() -> Void)?
    var onPlaybackEnded: (() -> Void)?
    var onPlayInfoChanged: ((PlayInfo) -> Void)?
    var onDismissWithPlayInfo: ((PlayInfo) -> Void)?

    private let playMode: VideoPlayerMode
    private let playContextCache: PlayContextCache?
    private let mediaWarmupManager: PlayerMediaWarmupManager?
    private let previewMuted: Bool
    private let viewModel: VideoPlayerViewModel
    private var cancelable = Set<AnyCancellable>()
    private var neighborPreloadTask: Task<Void, Never>?
    private var currentRetryKey: String
    private var hasRetriedCurrentItem = false
    private var isStopping = false
    private var feedNavigationTask: Task<Void, Never>?
    private var loadingHost: PlayerLoadingHost?
    private var pendingStartupFailure: String?
    private var pendingSeekRecovery: (() -> Bool)?
    private var isAwaitingPlaybackInstallation = true
    private var isAwaitingFirstFrame = true
    private var startupObservations = [NSKeyValueObservation]()
    private var startupStatusObservation: NSKeyValueObservation?

    init(playInfo: PlayInfo,
         playMode: VideoPlayerMode = .regular,
         playContextCache: PlayContextCache? = nil,
         mediaWarmupManager: PlayerMediaWarmupManager? = nil,
         previewMuted: Bool = true,
         startTimeOverride: Int? = nil)
    {
        self.playMode = playMode
        self.playContextCache = playContextCache
        self.mediaWarmupManager = mediaWarmupManager
        self.previewMuted = previewMuted
        viewModel = VideoPlayerViewModel(playInfo: playInfo,
                                         playMode: playMode,
                                         playContextCache: playContextCache,
                                         mediaWarmupManager: mediaWarmupManager,
                                         previewMuted: previewMuted,
                                         startTimeOverride: startTimeOverride)
        currentRetryKey = playInfo.sequenceKey
        super.init(nibName: nil, bundle: nil)
        if playMode == .preview {
            showsPlaybackControls = false
            allowsPictureInPicturePlayback = false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var currentPlayInfo: PlayInfo {
        viewModel.currentPlayInfo
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if playMode != .preview, let overlay = view {
            loadingHost = entranceLoadingHost ?? PlayerLoadingHost(parent: self, overlay: overlay,
                                           image: initialCoverImage,
                                           url: viewModel.currentPlayInfo.coverURL ?? data?.pic)
        }
        viewModel.sequenceProvider = sequenceProvider
        viewModel.onPlayInfoChanged = { [weak self] info in
            self?.handlePlayInfoChanged(info)
        }
        viewModel.onShowDetail = { [weak self] info in
            self?.showDetail(for: info)
        }
        viewModel.loadResult.receive(on: DispatchQueue.main).sink { [weak self] result in
            guard self?.isStopping == false else { return }
            switch result {
            case let .failure(err):
                self?.handleLoadFailure(message: err)
            case let .success(plugins):
                self?.neighborPreloadTask?.cancel()
                self?.isAwaitingPlaybackInstallation = false
                // Keep one loading surface until playback starts, covering AVKit's startup spinner.
                (plugins.first { $0 is BVideoPlayPlugin } as? BVideoPlayPlugin)?.onRestoreSeekFailure = { [weak self] isCurrent in
                    self?.handleRestoreSeekFailure(isCurrent: isCurrent)
                }
                self?.replacePlugins(with: plugins)
                self?.observePlaybackStartup()
                if let self, let loadingView = self.loadingHost?.view, loadingView.superview === self.view {
                    self.view.bringSubviewToFront(loadingView)
                }
                self?.neighborPreloadTask = Task { [weak self] in
                    await self?.viewModel.preloadNeighborsIfNeeded()
                }
            }
        }.store(in: &cancelable)

        if playMode == .regular {
            viewModel.onExit = { [weak self] in
                self?.dismiss(animated: true)
            }
        }

        if playMode == .feedFlow {
            let press = FeedNavigationPressRecognizer(target: self, action: #selector(handleFeedNavigationPress(_:)))
            press.allowedPressTypes = [UIPress.PressType.upArrow, .downArrow].map { NSNumber(value: $0.rawValue) }
            press.delegate = self
            view.addGestureRecognizer(press)
        }

        viewModel.load()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let message = pendingStartupFailure {
            pendingStartupFailure = nil
            showErrorAlertAndExit(message: message)
        } else {
            finishPendingSeekRecovery()
        }
    }

    override func stopPlayback() {
        guard !isStopping else { return }
        let dismissPlayInfo = viewModel.currentPlayInfo
        stopAsyncWork()
        super.stopPlayback()
        if playMode == .feedFlow {
            onDismissWithPlayInfo?(dismissPlayInfo)
        }
    }

    override func playerDidStart(player: AVPlayer) {
        // The previous item may resume while the next item's metadata is loading.
        guard !isAwaitingPlaybackInstallation, !isStopping else { return }
        guard playerVC.player === player, player.timeControlStatus == .playing else { return }
        pendingSeekRecovery = nil
        guard entranceLoadingHost == nil, isAwaitingFirstFrame, playerVC.isReadyForDisplay else { return }
        isAwaitingFirstFrame = false
        loadingHost?.fadeOut()
        loadingHost = nil
        initialCoverImage = nil
        switch playMode {
        case .preview:
            onPlaybackStarted?()
        case .feedFlow, .regular:
            break
        }
    }

    override func playerDidEnd(player: AVPlayer) {
        guard playMode == .preview, !isStopping else { return }
        onPlaybackEnded?()
    }

    private func observePlaybackStartup() {
        startupObservations.removeAll()
        startupStatusObservation = nil
        startupObservations.append(playerVC.observe(\.player, options: [.initial, .new]) { [weak self] controller, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopping else { return }
                self.startupStatusObservation = controller.player?.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                    Task { @MainActor [weak self, weak player] in
                        guard let self, let player, self.playerVC.player === player else { return }
                        self.playerDidStart(player: player)
                    }
                }
            }
        })
        startupObservations.append(playerVC.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.playerVC.player else { return }
                self.playerDidStart(player: player)
            }
        })
    }

    override func playerDidStall(player: AVPlayer) {
        guard playMode == .feedFlow else { return }
        attemptRetryOrShowRecovery(message: "播放卡住了，请选择重试或切换下一条。")
    }

    override func playerDidFail(player: AVPlayer) {
        guard playMode == .feedFlow else {
            super.playerDidFail(player: player)
            return
        }
        attemptRetryOrShowRecovery(message: "当前视频加载失败，请选择重试或切换下一条。")
    }

    private func handlePlayInfoChanged(_ info: PlayInfo) {
        isAwaitingPlaybackInstallation = true
        pendingSeekRecovery = nil
        isAwaitingFirstFrame = true
        startupObservations.removeAll()
        startupStatusObservation = nil
        neighborPreloadTask?.cancel()
        neighborPreloadTask = nil
        if playMode != .preview, !isStopping, let overlay = view {
            loadingHost?.remove()
            initialCoverImage = nil
            loadingHost = PlayerLoadingHost(parent: self, overlay: overlay, url: info.coverURL)
        }
        if currentRetryKey != info.sequenceKey {
            currentRetryKey = info.sequenceKey
            hasRetriedCurrentItem = false
        }
        onPlayInfoChanged?(info)
    }

    private func stopAsyncWork() {
        guard !isStopping else { return }
        isStopping = true
        feedNavigationTask?.cancel()
        startupObservations.removeAll()
        startupStatusObservation = nil
        loadingHost?.remove()
        loadingHost = nil
        initialCoverImage = nil
        neighborPreloadTask?.cancel()
        neighborPreloadTask = nil
        viewModel.cancelLoading()
        cancelable.removeAll()
        Task { [mediaWarmupManager] in
            await mediaWarmupManager?.cancelAll()
        }
    }

    private func handleRestoreSeekFailure(isCurrent: @escaping () -> Bool) {
        guard !isStopping, !isBeingDismissed, !isAwaitingPlaybackInstallation, isCurrent() else { return }
        if playMode == .preview {
            handleLoadFailure(message: "无法恢复播放位置。")
            return
        }
        pendingSeekRecovery = isCurrent
        finishPendingSeekRecovery()
    }

    private func finishPendingSeekRecovery() {
        guard let isCurrent = pendingSeekRecovery else { return }
        guard !isStopping, !isBeingDismissed, !isAwaitingPlaybackInstallation, isCurrent() else {
            pendingSeekRecovery = nil
            return
        }
        guard entranceLoadingHost == nil, isViewLoaded, view.window != nil else { return }
        pendingSeekRecovery = nil
        let itemFailed = playerVC.player?.currentItem?.status == .failed
        // A failed feed item is already handled by playerDidFail and its retry budget.
        if playMode == .feedFlow, itemFailed { return }
        isAwaitingFirstFrame = false
        loadingHost?.remove()
        loadingHost = nil
        initialCoverImage = nil
        if !itemFailed { playerVC.showsPlaybackControls = true }
        guard presentedViewController == nil else { return }
        if itemFailed {
            showErrorAlertAndExit(message: "无法恢复播放位置。")
            return
        }
        guard playerVC.player?.timeControlStatus != .waitingToPlayAtSpecifiedRate else { return }
        let alert = UIAlertController(title: "播放异常", message: "无法恢复播放位置。可手动调整进度或继续播放。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        present(alert, animated: true)
    }

    private func handleLoadFailure(message: String) {
        switch playMode {
        case .preview:
            onLoadFailure?(message)
        case .feedFlow:
            attemptRetryOrShowRecovery(message: message)
        case .regular:
            guard isViewLoaded, view.window != nil else {
                pendingStartupFailure = message
                return
            }
            showErrorAlertAndExit(message: message)
        }
    }

    private func attemptRetryOrShowRecovery(message: String) {
        guard !hasRetriedCurrentItem else {
            showFeedFlowRecoveryAlert(message: message)
            return
        }
        hasRetriedCurrentItem = true
        viewModel.retryCurrent()
    }

    private func showFeedFlowRecoveryAlert(message: String) {
        let alert = UIAlertController(title: "播放异常", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in
            self?.hasRetriedCurrentItem = true
            self?.viewModel.retryCurrent()
        })
        alert.addAction(UIAlertAction(title: "下一条", style: .default) { [weak self] _ in
            Task { [weak self] in
                if await self?.viewModel.playNextFromSequence() == false {
                    self?.dismiss(animated: true)
                }
            }
        })
        alert.addAction(UIAlertAction(title: "关闭", style: .cancel))
        present(alert, animated: true)
    }

    private func showDetail(for info: PlayInfo) {
        guard playMode != .preview else { return }
        let detailVC: VideoDetailViewController
        if let seasonId = info.seasonId, seasonId > 0 {
            detailVC = VideoDetailViewController.create(seasonId: seasonId)
        } else {
            detailVC = VideoDetailViewController.create(aid: info.aid, cid: info.cid, epid: info.epid)
        }
        // AVKit's information panel may already be presented above the player.
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        detailVC.present(from: presenter, direatlyEnterVideo: false)
    }

    private var canNavigateFeedWithRemote: Bool {
        playMode == .feedFlow && presentingViewController != nil && viewIfLoaded?.window != nil &&
            !isStopping && !isBeingDismissed && presentedViewController == nil &&
            playerVC.presentedViewController == nil && isPlayingWithHiddenTransportBar
    }

    @objc private func handleFeedNavigationPress(_ gesture: FeedNavigationPressRecognizer) {
        guard gesture.state == .began, let direction = gesture.direction,
              canNavigateFeedWithRemote, feedNavigationTask == nil else { return }
        feedNavigationTask = Task { [weak self] in
            guard let self else { return }
            defer { feedNavigationTask = nil }
            if direction == .downArrow {
                _ = await viewModel.playNextFromSequence()
            } else {
                _ = await viewModel.playPreviousFromSequence()
            }
        }
    }
}

extension VideoPlayerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        canNavigateFeedWithRemote
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        canNavigateFeedWithRemote
    }
}

private final class FeedNavigationPressRecognizer: UIGestureRecognizer {
    private(set) var direction: UIPress.PressType?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        guard state == .possible,
              let press = presses.first(where: { $0.type == .upArrow || $0.type == .downArrow }) else { return }
        direction = press.type
        state = .began
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        guard state == .began, let direction, presses.contains(where: { $0.type == direction }) else { return }
        state = .ended
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        state = .cancelled
    }

    override func reset() {
        super.reset()
        direction = nil
    }
}
