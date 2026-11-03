//
//  DebugPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit
import UIKit
import SwiftUI

@MainActor
private final class DebugOverlayState: ObservableObject {
    @Published var text = ""
}

private struct DebugOverlayView: View {
    @ObservedObject var state: DebugOverlayState

    var body: some View {
        Text(state.text)
            .font(.system(size: 26))
            .foregroundStyle(.white)
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.black.opacity(0.8))
            .allowsHitTesting(false)
            .accessibilityIdentifier("player.debugOverlay")
    }
}

class DebugPlugin: NSObject, CommonPlayerPlugin {
    private let displayState = DebugOverlayState()
    private var debugHost: UIHostingController<DebugOverlayView>?
    private weak var containerView: UIView?
    private var debugTimer: Timer?
    private weak var player: AVPlayer?
    private var debugEnable: Bool { debugTimer?.isValid ?? false }

    var customInfo: String = ""
    var additionDebugInfo: (() -> String)?

    func addViewToPlayerOverlay(container: UIView) {
        containerView = container
    }

    func playerDidChange(player: AVPlayer) {
        self.player = player
    }

    func addMenuItems(current: inout [UIMenuElement]) -> [UIMenuElement] {
        let debugEnableImage = UIImage(systemName: "terminal.fill")
        let debugDisableImage = UIImage(systemName: "terminal")
        let debugAction = UIAction(title: "Debug", image: debugEnable ? debugEnableImage : debugDisableImage) {
            [weak self] action in
            guard let self = self else { return }
            if self.debugEnable {
                self.stopDebug()
                action.image = debugDisableImage
            } else {
                action.image = debugEnableImage
                self.startDebug()
            }
        }
        if let setting = current.compactMap({ $0 as? UIMenu })
            .first(where: { $0.identifier == UIMenu.Identifier(rawValue: "setting") })
        {
            var child = setting.children
            child.append(debugAction)
            if let index = current.firstIndex(of: setting) {
                current[index] = setting.replacingChildren(child)
            }
            return []
        }
        return [debugAction]
    }

    isolated deinit {
        debugTimer?.invalidate()
        removeDebugOverlay()
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        stopDebug()
        removeDebugOverlay()
        containerView = nil
        player = nil
    }

    private func startDebug() {
        guard !debugEnable else { return }
        if debugHost == nil {
            guard let container = containerView else { return }
            var responder: UIResponder? = container
            while let current = responder, !(current is UIViewController) { responder = current.next }
            guard let owner = responder as? UIViewController else { return }
            let host = UIHostingController(rootView: DebugOverlayView(state: displayState))
            host.safeAreaRegions = []
            host.sizingOptions = .intrinsicContentSize
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            owner.addChild(host)
            container.addSubview(host.view)
            host.view.snp.makeConstraints { make in
                make.top.equalToSuperview().offset(12)
                make.right.equalToSuperview().offset(-12)
                make.width.equalTo(800)
            }
            host.didMove(toParent: owner)
            debugHost = host
        }
        debugHost?.view.isHidden = false
        debugTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop by this main-actor method.
            MainActor.assumeIsolated {
                let info = self?.fetchDebugInfo()
                self?.displayState.text = info ?? ""
            }
        }
    }

    private func stopDebug() {
        debugTimer?.invalidate()
        debugTimer = nil
        debugHost?.view.isHidden = true
    }

    private func removeDebugOverlay() {
        debugHost?.willMove(toParent: nil)
        debugHost?.view.removeFromSuperview()
        debugHost?.removeFromParent()
        debugHost = nil
    }

    private func fetchDebugInfo() -> String {
        let bitrateStr: (Double) -> String = {
            bit in
            String(format: "%.2fMbps", bit / 1024.0 / 1024.0)
        }
        guard let player else { return "Player no init" }

        var logs = """
        time control status: \(player.timeControlStatus.rawValue) \(player.reasonForWaitingToPlay?.rawValue ?? "")
        player status:\(player.status.rawValue)
        """

        guard let log = player.currentItem?.accessLog() else { return logs }
        guard let item = log.events.last else { return logs }
        // 完整 uri 有几百字符，会把浮层其他信息挤掉，只显示 host（完整地址在日志里）
        let host = URLComponents(string: item.uri ?? "")?.host ?? "-"
        let addr = item.serverAddress ?? ""
        let changes = item.numberOfServerAddressChanges
        let dropped = item.numberOfDroppedVideoFrames
        let stalls = item.numberOfStalls
        let averageAudioBitrate = item.averageAudioBitrate
        let averageVideoBitrate = item.averageVideoBitrate
        let indicatedBitrate = item.indicatedBitrate
        let observedBitrate = item.observedBitrate
        logs += """
        host:\(host), ip:\(addr), change:\(changes)
        drop:\(dropped) stalls:\(stalls)
        bitrate audio:\(bitrateStr(averageAudioBitrate)), video: \(bitrateStr(averageVideoBitrate))
        observedBitrate:\(bitrateStr(observedBitrate))
        indicatedAverageBitrate:\(bitrateStr(indicatedBitrate))
        """

        if let additionDebugInfo = additionDebugInfo?(), !additionDebugInfo.isEmpty {
            logs = additionDebugInfo + "\n" + logs
        }
        if customInfo.isEmpty == false {
            logs = logs + "\n" + customInfo
        }
        return logs
    }
}
