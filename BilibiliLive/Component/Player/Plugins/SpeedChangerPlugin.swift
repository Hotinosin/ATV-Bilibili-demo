//
//  SpeedChangerPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit
import SwiftUI

private struct SpeedNotificationView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 26))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .frame(width: 300, height: 60)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
            .allowsHitTesting(false)
            .accessibilityIdentifier("player.speedNotification")
    }
}

class SpeedChangerPlugin: NSObject, CommonPlayerPlugin {
    private var notifyHost: UIHostingController<SpeedNotificationView>?
    private var notificationTask: Task<Void, Never>?
    private weak var containerView: UIView?
    private weak var player: AVPlayer?
    private weak var playerVC: AVPlayerViewController?
    private var hasShownSpeedNotification = false

    @Published private(set) var currentPlaySpeed: PlaySpeed = .default

    func addViewToPlayerOverlay(container: UIView) {
        containerView = container
    }

    private func fadeOutNotifyView() {
        UIView.animate(withDuration: 1.0) { [weak self] in
            self?.notifyHost?.view.alpha = 0.0
        }
    }

    private func scheduleNotificationRemoval() {
        notificationTask?.cancel()
        notificationTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.fadeOutNotifyView()
                try await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.removeNotification()
                self?.notificationTask = nil
            } catch { return }
        }
    }

    private func removeNotification() {
        notifyHost?.willMove(toParent: nil)
        notifyHost?.view.removeFromSuperview()
        notifyHost?.removeFromParent()
        notifyHost = nil
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        notificationTask?.cancel()
        notificationTask = nil
        removeNotification()
        containerView = nil
        player = nil
        self.playerVC = nil
    }

    isolated deinit {
        notificationTask?.cancel()
        removeNotification()
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC

        currentPlaySpeed = Settings.mediaPlayerSpeed
        playerVC.speeds = []
    }

    func playerDidChange(player: AVPlayer) {
        self.player = player
    }

    func playerWillStart(player: AVPlayer) {
        player.defaultRate = currentPlaySpeed.value
    }

    func playerDidStart(player: AVPlayer) {
        guard !hasShownSpeedNotification else { return }
        hasShownSpeedNotification = true

        // 只有在速度不为默认值1时才显示提示
        guard currentPlaySpeed != .default else { return }

        guard let container = containerView else { return }
        var responder: UIResponder? = container
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard let owner = responder as? UIViewController else { return }
        let host = UIHostingController(rootView: SpeedNotificationView(text: "播放速度设置为 \(currentPlaySpeed.name)"))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        owner.addChild(host)
        container.addSubview(host.view)
        host.view.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.equalTo(300)
            make.height.equalTo(60)
        }
        host.didMove(toParent: owner)
        notifyHost = host
        scheduleNotificationRemoval()
    }

    func addMenuItems(current: inout [UIMenuElement]) -> [UIMenuElement] {
        let gearImage = UIImage(systemName: "gearshape")

        let speedAction = UIMenu(title: "播放速度", options: [.singleSelection], children: PlaySpeed.blDefaults.map { playSpeed in
                UIAction(title: playSpeed.name, state: Settings.mediaPlayerSpeed == playSpeed ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    Settings.mediaPlayerSpeed = playSpeed
                    player?.currentItem?.audioTimePitchAlgorithm = .timeDomain
                    player?.defaultRate = playSpeed.value
                    if let player, player.rate != 0 { player.rate = playSpeed.value }
                    currentPlaySpeed = playSpeed
                }
        })
        let video = UIMenu(title: "视频", image: UIImage(systemName: "film"), identifier: UIMenu.Identifier("video"), children: [speedAction])
        let contentMatch = UIAction(title: "匹配视频内容", state: Settings.contentMatch ? .on : .off) { [weak self] _ in
            Settings.contentMatch.toggle()
            (self?.playerVC?.parent as? CommonPlayerViewController)?.updateMenus()
        }
        let hdrOnly = UIAction(title: "仅在 HDR 视频匹配视频内容", state: Settings.contentMatchOnlyInHDR ? .on : .off) { [weak self] _ in
            Settings.contentMatchOnlyInHDR.toggle()
            (self?.playerVC?.parent as? CommonPlayerViewController)?.updateMenus()
        }
        let menu = UIMenu(title: "设置", image: gearImage, identifier: UIMenu.Identifier(rawValue: "setting"), children: [contentMatch, hdrOnly])
        return [video, menu]
    }
}

struct PlaySpeed: Codable, Sendable {
    var name: String
    var value: Float
}

extension PlaySpeed: Equatable {
    static let `default` = PlaySpeed(name: "1X", value: 1)

    static let blDefaults = [
        PlaySpeed(name: "0.5X", value: 0.5),
        PlaySpeed(name: "0.75X", value: 0.75),
        PlaySpeed(name: "1X", value: 1),
        PlaySpeed(name: "1.25X", value: 1.25),
        PlaySpeed(name: "1.5X", value: 1.5),
        PlaySpeed(name: "1.75X", value: 1.75),
        PlaySpeed(name: "2X", value: 2),
    ]
}
