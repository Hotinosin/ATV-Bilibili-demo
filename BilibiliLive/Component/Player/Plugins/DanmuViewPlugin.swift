//
//  DanmuViewPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/23.
//

import AVKit
import Combine
import UIKit

@MainActor
protocol DanmuProviderProtocol {
    var observerPlayerTime: Bool { get }
    var onSendTextModel: PassthroughSubject<DanmakuTextCellModel, Never> { get }
    func playerTimeChange(time: TimeInterval)
    func stop()
}

@MainActor
class DanmuViewPlugin: NSObject {
    let danMuView = DanmakuView()

    init(provider: DanmuProviderProtocol) {
        danmuProvider = provider
        super.init()
        provider.onSendTextModel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.shoot($0)
            }.store(in: &cancellable)

        Defaults.shared.$showDanmu
            .receive(on: DispatchQueue.main)
            .sink {
                [weak self] in
                self?.danMuView.isHidden = !$0
                if !$0 {
                    self?.danMuView.pause()
                    self?.danMuView.clean()
                } else if self?.currentPlayer?.rate ?? 0 > 0 {
                    self?.danMuView.play()
                }
            }.store(in: &cancellable)
    }

    private let danmuProvider: DanmuProviderProtocol
    private var timeObserver: Any?
    private weak var currentPlayer: AVPlayer? // 保存当前 player 的弱引用
    private var cancellable = Set<AnyCancellable>()

    private func shoot(_ model: DanmakuCellModel) {
        // 当显示区域小于1时,将底部弹幕转为浮动弹幕
        if danMuView.displayArea < 1, model.type == .bottom {
            if let shootModel = model as? DanmakuTextCellModel {
                shootModel.type = .floating
                danMuView.shoot(danmaku: shootModel)
                return
            }
        }

        danMuView.shoot(danmaku: model)
    }
}

extension DanmuViewPlugin: CommonPlayerPlugin {
    func playerDidChange(player: AVPlayer) {
        // 清理旧的 observer（必须用旧的 player 来移除）
        if let timeObserver, let currentPlayer {
            currentPlayer.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }

        // 保存新的 player 引用
        currentPlayer = player

        // 清空当前显示的弹幕，准备重新同步
        danMuView.clean()
    }

    func playerWillStart(player: AVPlayer) {
        guard danmuProvider.observerPlayerTime else {
            return
        }

        // 清理旧的 observer（如果有）
        if let timeObserver, let currentPlayer {
            currentPlayer.removeTimeObserver(timeObserver)
        }

        // 保存新的 player 引用
        currentPlayer = player

        // 添加新的 observer 并保存引用
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1),
                                                      queue: .main)
        { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.currentPlayer === player else { return }
                if !Defaults.shared.showDanmu { return }
                self.danmuProvider.playerTimeChange(time: time.seconds)
            }
        }
    }

    func playerDidCleanUp(player: AVPlayer) {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        currentPlayer = nil
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        danmuProvider.stop()
        danMuView.clean()
    }

    func addViewToPlayerOverlay(container: UIView) {
        container.addSubview(danMuView)
        danMuView.makeConstraintsToBindToSuperview()
        danMuView.setNeedsLayout()
        danMuView.layoutIfNeeded()
        danMuView.paddingTop = 5
        danMuView.trackHeight = 50
        danMuView.displayArea = Settings.danmuArea.percent
        danMuView.recaculateTracks()
    }

    func playerDidStart(player: AVPlayer) {
        if Defaults.shared.showDanmu { danMuView.play() }
    }

    func playerDidPause(player: AVPlayer) {
        danMuView.pause()
    }

    func addMenuItems(current: inout [UIMenuElement]) -> [UIMenuElement] {
        let visibility = UIAction(title: "显示弹幕", state: Defaults.shared.showDanmu ? .on : .off) { action in
            Defaults.shared.showDanmu.toggle()
            action.state = Defaults.shared.showDanmu ? .on : .off
        }
        let mask = UIAction(title: "弹幕防挡", state: Settings.danmuMask ? .on : .off) { action in
            Settings.danmuMask.toggle()
            action.state = Settings.danmuMask ? .on : .off
        }
        let area = UIMenu(title: "弹幕显示范围", options: [.singleSelection], children: DanmuArea.allCases.map { area in
            UIAction(title: area.title, state: area == Settings.danmuArea ? .on : .off) { [weak self] _ in
                Settings.danmuArea = area
                self?.danMuView.displayArea = area.percent
            }
        })
        let duration = UIMenu(title: "弹幕展示时长", options: [.singleSelection], children: [4.0, 6.0, 8.0].map { value in
            UIAction(title: "\(Int(value)) 秒", state: value == Settings.danmuDuration ? .on : .off) { _ in
                Settings.danmuDuration = value
            }
        })
        let filter = UIMenu(title: "弹幕屏蔽等级", options: [.singleSelection], children: (Int32(1)...10).map { value in
            UIAction(title: "\(value)", state: value == Settings.danmuAILevel ? .on : .off) { _ in
                Settings.danmuAILevel = value
            }
        })
        return [UIMenu(title: "弹幕", image: UIImage(systemName: "text.alignleft"),
                       identifier: UIMenu.Identifier("danmu"), children: [visibility, mask, area, duration, filter])]
    }
}
