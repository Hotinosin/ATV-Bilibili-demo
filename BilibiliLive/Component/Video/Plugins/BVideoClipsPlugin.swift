//
//  BVideoClipsPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit

class BVideoClipsPlugin: NSObject, CommonPlayerPlugin {
    let clipInfos: [VideoPlayURLInfo.ClipInfo]

    private var observers = [Any]()
    private var skippedClips = Set<Int>()
    private weak var playerVC: AVPlayerViewController?

    init(clipInfos: [VideoPlayURLInfo.ClipInfo]) {
        self.clipInfos = clipInfos
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
    }

    func playerWillStart(player: AVPlayer) {
        playerDidCleanUp(player: player)
        for (index, clip) in clipInfos.enumerated() {
            let start = CMTime(seconds: clip.start, preferredTimescale: 1)
            let end = CMTime(seconds: clip.end, preferredTimescale: 1)
            let startObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: start)], queue: .main) {
                [weak player, weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let action: @MainActor () -> Void = { [weak self, weak player] in
                        self?.skippedClips.insert(index)
                        player?.seek(to: CMTime(seconds: Double(clip.end), preferredTimescale: 1), toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    if !self.skippedClips.contains(index), Settings.autoSkip {
                        action()
                    } else {
                        let action = UIAction(title: clip.customText) { _ in
                            MainActor.assumeIsolated { action() }
                        }
                        self.playerVC?.contextualActions = [action]
                    }
                }
            }
            observers.append(startObserver)

            let endObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)], queue: .main) {
                [weak self] in
                MainActor.assumeIsolated { self?.playerVC?.contextualActions = [] }
            }
            observers.append(endObserver)
        }
    }

    func playerDidCleanUp(player: AVPlayer) {
        for observer in observers {
            player.removeTimeObserver(observer)
        }
        observers.removeAll()
    }
}
