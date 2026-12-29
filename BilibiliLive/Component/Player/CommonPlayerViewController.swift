//
//  CommonPlayerViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/23.
//  ## [2026-12-30]
//  - Gate custom playback gestures on the native transport bar and PiP state.
//

import AVKit
import UIKit

class CommonPlayerViewController: UIViewController {
    let playerVC = AVPlayerViewController()
    var playerContentOverlayView: UIView? { playerVC.contentOverlayView }
    private var activePlugins = [CommonPlayerPlugin]()
    private var isInstallingPlugins = false
    private var transportBarVisible = false
    var isPlayingWithHiddenTransportBar: Bool {
        playerVC.player?.timeControlStatus == .playing && !transportBarVisible &&
            !PipRecorder.shared.playingPipViewController.contains { $0 === self }
    }
    private var observations = Set<NSKeyValueObservation>()
    private var rateObserver: NSKeyValueObservation?
    private var statusObserver: NSKeyValueObservation?
    private weak var startedPlayerItem: AVPlayerItem?
    private var playToEndObserver: Any?
    private var playbackStalledObserver: Any?
    private var isEnd = false
    private var isRestoringFromPip = false
    private var hasStoppedPlayback = false
    private let startupTime = ContinuousClock.now
    private var reportedFirstFrame = false
    /// 新 AVPlayerItem ready 后是否自动 play。换 CDN host 等场景可临时关掉，由调用方按用户暂停状态决定是否续播。
    var autoPlayWhenReady = true
    var showsPlaybackControls = true
    var allowsPictureInPicturePlayback = true

    isolated deinit {
        cleanUpPlayerOnExit(force: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(playerVC)
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)
        playerVC.view.snp.makeConstraints { $0.edges.equalToSuperview() }
        playerVC.showsPlaybackControls = showsPlaybackControls
        playerVC.allowsPictureInPicturePlayback = allowsPictureInPicturePlayback
        playerVC.delegate = self

        let playerObservation = playerVC.observe(\.player, options: [.old, .new]) { [weak self] vc, obs in
            // KVO is synchronous with this main-actor UI property's mutation.
            MainActor.assumeIsolated {
                Logger.debug("player changed: \(String(describing: obs.oldValue)) -> \(String(describing: obs.newValue))")
                if let oldPlayer = obs.oldValue, let oldPlayer {
                    self?.activePlugins.forEach { $0.playerDidCleanUp(player: oldPlayer) }
                }
                self?.playerDidChange(player: vc.player)
            }
        }
        observations.insert(playerObservation)
        observations.insert(playerVC.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.playerVC.isReadyForDisplay, !self.reportedFirstFrame else { return }
                self.reportedFirstFrame = true
                let elapsed = self.startupTime.duration(to: .now).components
                let milliseconds = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
                Logger.info("[startup] first video frame ready in \(milliseconds)ms")
            }
        })
        activePlugins.forEach { $0.playerDidLoad(playerVC: playerVC) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if shouldEndPlayback { stopPlayback() }
    }

    var shouldEndPlayback: Bool {
        let isPictureInPictureRunning = PipRecorder.shared.playingPipViewController.contains { $0.playerVC == playerVC }
        return (isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true) && !isPictureInPictureRunning
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        return [playerVC.view]
    }

    func addPlugin(plugin: CommonPlayerPlugin) {
        if activePlugins.contains(where: { $0 == plugin }) {
            return
        }
        plugin.addViewToPlayerOverlay(container: playerVC.contentOverlayView!)
        plugin.transportBarVisibilityDidChange(transportBarVisible)
        activePlugins.append(plugin)
        plugin.playerDidLoad(playerVC: playerVC)
        if !isInstallingPlugins, playerVC.transportBarCustomMenuItems.isEmpty == false {
            updateMenus()
        }
    }

    func replacePlugins(with plugins: [CommonPlayerPlugin]) {
        removeAllPlugins()
        isInstallingPlugins = true
        plugins.forEach { addPlugin(plugin: $0) }
        isInstallingPlugins = false
        updateMenus()
    }

    func removePlugin(plugin: CommonPlayerPlugin) {
        let removingPlugins = activePlugins.filter { $0 == plugin }
        removingPlugins.forEach { $0.playerWillCleanUp(playerVC: playerVC) }
        if let player = playerVC.player {
            removingPlugins.forEach { $0.playerDidCleanUp(player: player) }
        }
        activePlugins.removeAll { $0 == plugin }
    }

    func removeAllPlugins() {
        guard !activePlugins.isEmpty else { return }
        activePlugins.forEach { $0.playerWillCleanUp(playerVC: playerVC) }
        if let player = playerVC.player {
            Logger.debug("removeAllPlugins: clean up player: \(player)")
            activePlugins.forEach { $0.playerDidCleanUp(player: player) }
        }
        activePlugins.removeAll()
    }

    func playerWillStart(player: AVPlayer) {}
    func playerDidStart(player: AVPlayer) {}
    func playerDidEnd(player: AVPlayer) {}
    func playerDidStall(player: AVPlayer) {}
    func playerDidFail(player: AVPlayer) {}

    func showErrorAlertAndExit(title: String = "播放失败", message: String = "未知错误") {
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let actionOk = UIAlertAction(title: "OK", style: .default) {
            [weak self] _ in
            self?.dismiss(animated: true, completion: nil)
        }
        alertController.addAction(actionOk)
        present(alertController, animated: true, completion: nil)
    }

    func updateMenus() {
        var menus = [UIMenuElement]()
        for activePlugin in activePlugins {
            let newMenus = activePlugin.addMenuItems(current: &menus)
            menus.append(contentsOf: newMenus)
        }
        let order = ["danmu", "video", "setting"]
        menus = menus.enumerated().sorted { lhs, rhs in
            let left = (lhs.element as? UIMenu)?.identifier.rawValue ?? ""
            let right = (rhs.element as? UIMenu)?.identifier.rawValue ?? ""
            let l = left == "setting" ? order.count + 1 : (order.firstIndex(of: left) ?? order.count)
            let r = right == "setting" ? order.count + 1 : (order.firstIndex(of: right) ?? order.count)
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
        playerVC.transportBarCustomMenuItems = menus
    }

    func stopPlayback() {
        cleanUpPlayerOnExit(force: true)
    }

    func currentPlaybackTimeInSeconds() -> Int? {
        guard let seconds = playerVC.player?.currentTime().seconds,
              seconds.isFinite,
              seconds > 0
        else {
            return nil
        }
        return Int(seconds.rounded(.down))
    }

    private func cleanUpPlayerOnExit(force: Bool = false) {
        guard !hasStoppedPlayback, force || shouldEndPlayback else { return }
        hasStoppedPlayback = true
        activePlugins.forEach { $0.playerDidDismiss(playerVC: playerVC) }

        // AVKit's display observation must end before its backing layer is released.
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        cleanUpObserver()

        let player = playerVC.player
        player?.pause()
        // Plugins may still be preparing the first AVPlayer. Always run their
        // cleanup hook even when playerVC.player has not been installed yet.
        removeAllPlugins()
        player?.replaceCurrentItem(with: nil)
        playerVC.player = nil
    }

    private func cleanUpObserver() {
        rateObserver = nil
        statusObserver = nil
        startedPlayerItem = nil
        if let playToEndObserver {
            NotificationCenter.default.removeObserver(playToEndObserver)
        }
        playToEndObserver = nil
        if let playbackStalledObserver {
            NotificationCenter.default.removeObserver(playbackStalledObserver)
        }
        playbackStalledObserver = nil
    }
}

extension CommonPlayerViewController {
    private func playerDidChange(player: AVPlayer?) {
        if let player {
            activePlugins.forEach { $0.playerDidChange(player: player) }
            rateObserver = player.observe(\.rate, options: [.old, .new]) {
                [weak self] _player, obs in
                DispatchQueue.main.async { [weak self] in
                    self?.playerRateDidChange(player: player)
                }
            }
            if let playItem = player.currentItem {
                observePlayerItem(playItem)
            }
            if !isInstallingPlugins { updateMenus() }
        } else {
            cleanUpObserver()
        }
    }

    private func playerRateDidChange(player: AVPlayer) {
        guard playerVC.player === player else { return }
        if player.rate > 0 {
            activePlugins.forEach { $0.playerDidStart(player: player) }
            playerDidStart(player: player)
        } else if player.rate == 0 {
            if !isEnd {
                activePlugins.forEach { $0.playerDidPause(player: player) }
            }
        }
    }

    private func observePlayerItem(_ playerItem: AVPlayerItem) {
        statusObserver = playerItem.observe(\.status, options: [.initial, .new, .old]) {
            [weak self] item, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, let player = self.playerVC.player,
                      player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    guard self.startedPlayerItem !== item else { return }
                    self.startedPlayerItem = item
                    self.isEnd = false
                    self.activePlugins.forEach { $0.playerWillStart(player: player) }
                    self.playerWillStart(player: player)
                    if self.autoPlayWhenReady { player.play() }
                case .failed:
                    if self.activePlugins.contains(where: { $0.tryRecoverFromFailure(player: player) }) { return }
                    self.activePlugins.forEach { $0.playerDidFail(player: player) }
                    self.playerDidFail(player: player)
                default:
                    break
                }
            }
        }
        if let playToEndObserver {
            NotificationCenter.default.removeObserver(playToEndObserver)
        }
        playToEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let player = self.playerVC.player else { return }
                self.isEnd = true
                self.activePlugins.forEach { $0.playerDidEnd(player: player) }
                self.playerDidEnd(player: player)
            }
        }
        if let playbackStalledObserver {
            NotificationCenter.default.removeObserver(playbackStalledObserver)
        }
        playbackStalledObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: playerItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.playerVC.player else { return }
                self.activePlugins.forEach { $0.playerDidStall(player: player) }
                if self.activePlugins.contains(where: { $0.handlesPlaybackStall(player: player) }) { return }
                self.playerDidStall(player: player)
            }
        }
    }
}

extension CommonPlayerViewController: @MainActor AVPlayerViewControllerDelegate {
    func playerViewController(_ playerViewController: AVPlayerViewController,
                              willTransitionToVisibilityOfTransportBar visible: Bool,
                              with coordinator: AVPlayerViewControllerAnimationCoordinator) {
        transportBarVisible = visible
        coordinator.addCoordinatedAnimations {
            self.activePlugins.forEach { $0.transportBarVisibilityDidChange(visible) }
        }
    }

    @objc func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
        if let presentedViewController = UIViewController.topMostViewController() as? CommonPlayerViewController,
           presentedViewController.playerVC == playerViewController
        {
            dismiss(animated: true)
            return false
        }
        return false
    }

    @objc func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_: AVPlayerViewController) -> Bool {
        return true
    }

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isRestoringFromPip = false
        PipRecorder.shared.playingPipViewController.append(self)
    }

    func playerViewController(_ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError error: Error) {
        PipRecorder.shared.playingPipViewController.removeAll { $0.playerVC == playerViewController }
        if shouldEndPlayback { stopPlayback() }
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        PipRecorder.shared.playingPipViewController.removeAll { $0.playerVC == playerViewController }
        if !isRestoringFromPip {
            // 用户点 ✕ 关闭 PiP，清理资源
            stopPlayback()
        }
        isRestoringFromPip = false
    }

    @objc func playerViewController(_ playerViewController: AVPlayerViewController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void)
    {
        let presentedViewController = UIViewController.topMostViewController()
        guard let containerPlayer = PipRecorder.shared.playingPipViewController.first(where: { $0.playerVC == playerViewController }) else {
            completionHandler(false)
            return
        }
        isRestoringFromPip = true
        if presentedViewController is CommonPlayerViewController {
            let parent = presentedViewController.presentingViewController
            presentedViewController.dismiss(animated: false) {
                parent?.present(containerPlayer, animated: false)
                completionHandler(true)
            }
        } else {
            presentedViewController.present(containerPlayer, animated: false) {
                completionHandler(true)
            }
        }
    }

    @MainActor class PipRecorder {
        static let shared = PipRecorder()
        var playingPipViewController = [CommonPlayerViewController]()
    }
}
