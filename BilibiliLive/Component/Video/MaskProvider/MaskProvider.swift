//
//  MaskProvider.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/6/10.
//
import AVKit

@MainActor
protocol MaskProvider: AnyObject {
    func start()
    func stop()
    @MainActor
    func getMask(for time: CMTime, frame: CGRect, onGet: @escaping @MainActor @Sendable (CALayer) -> Void)
    func needVideoOutput() -> Bool
    func setVideoOutout(ouput: AVPlayerItemVideoOutput)
    func preferFPS() -> Int
}

extension MaskProvider {
    func start() {}
    func stop() {}
}
