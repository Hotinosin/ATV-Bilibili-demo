//
//  MaskViewPugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit
import Combine
import UIKit

class MaskViewPugin: NSObject, CommonPlayerPlugin {
    weak var maskView: UIView?
    var maskProvider: MaskProvider
    private var observer: Any?
    private var videoOutput: AVPlayerItemVideoOutput?
    private weak var observedPlayer: AVPlayer?
    private weak var outputItem: AVPlayerItem?
    private var visibilitySubscription: AnyCancellable?

    init(maskView: UIView, maskProvider: MaskProvider) {
        self.maskView = maskView
        self.maskProvider = maskProvider
    }

    isolated deinit {
        cleanUp()
    }

    func playerDidChange(player: AVPlayer) {
        cleanUp()
        observedPlayer = player
        if Defaults.shared.showDanmu { maskProvider.start() }
        if maskProvider.needVideoOutput() {
            setUpOutput(player: player)
        }

        let timePerFrame = CMTime(value: 1, timescale: CMTimeScale(maskProvider.preferFPS()))
        observer = player.addPeriodicTimeObserver(forInterval: timePerFrame, queue: .main) {
            [weak self, weak player] time in
            MainActor.assumeIsolated {
                guard let self, let player, self.observedPlayer === player, let maskView = self.maskView, !maskView.isHidden else { return }
                self.maskProvider.getMask(for: time, frame: maskView.frame) {
                    [weak self, weak player, weak maskView] maskLayer in
                    guard let player, self?.observedPlayer === player else { return }
                    maskView?.layer.mask = maskLayer
                }
            }
        }
    }

    func playerDidCleanUp(player: AVPlayer) {
        cleanUp()
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        visibilitySubscription = nil
        cleanUp()
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        visibilitySubscription = Defaults.shared.$showDanmu
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled, observedPlayer != nil {
                    maskProvider.start()
                } else {
                    maskProvider.stop()
                    maskView?.layer.mask = nil
                }
            }
    }

    private func cleanUp() {
        maskProvider.stop()
        if let observer, let observedPlayer {
            observedPlayer.removeTimeObserver(observer)
        }
        observer = nil
        observedPlayer = nil
        if let videoOutput, let outputItem {
            outputItem.remove(videoOutput)
        }
        videoOutput = nil
        outputItem = nil
        maskView?.layer.mask = nil
    }

    private func setUpOutput(player: AVPlayer) {
        guard videoOutput == nil, let videoItem = player.currentItem else { return }
        let pixelBuffAttributes = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ]
        let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: pixelBuffAttributes)
        videoItem.add(videoOutput)
        outputItem = videoItem
        self.videoOutput = videoOutput
        maskProvider.setVideoOutout(ouput: videoOutput)
    }
}
