//
//  VideoPlayerInfoTabsPlugin.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/5.
//

import AVKit
import UIKit
import SwiftUI

final class VideoPlayerInfoTabsPlugin: NSObject, CommonPlayerPlugin {
    private let commentsInfoViewController: VideoPlayerCommentsInfoViewController
    private let actionInfoViewController: VideoPlayerActionInfoViewController
    private weak var playerVC: AVPlayerViewController?

    init(detail: VideoDetail?, aid: Int) {
        commentsInfoViewController = VideoPlayerCommentsInfoViewController(aid: detail?.View.aid ?? aid)
        actionInfoViewController = VideoPlayerActionInfoViewController(detail: detail)
        super.init()
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
        var controllers = playerVC.customInfoViewControllers.filter {
            $0 !== commentsInfoViewController && $0 !== actionInfoViewController
        }
        controllers.append(commentsInfoViewController)
        controllers.append(actionInfoViewController)
        playerVC.customInfoViewControllers = sortedVideoInfoControllers(controllers)
    }

    func playerDidDismiss(playerVC: AVPlayerViewController) { removeCustomInfoViewControllers() }
    func playerWillCleanUp(playerVC: AVPlayerViewController) { removeCustomInfoViewControllers() }

    private func removeCustomInfoViewControllers() {
        playerVC?.customInfoViewControllers.removeAll {
            $0 === commentsInfoViewController || $0 === actionInfoViewController
        }
    }
}

@MainActor func sortedVideoInfoControllers(_ controllers: [UIViewController]) -> [UIViewController] {
    let order = ["合集", "评论", "简介", "互动", "视频选集"]
    return controllers.sorted {
        (order.firstIndex(of: $0.title ?? "") ?? order.count) <
            (order.firstIndex(of: $1.title ?? "") ?? order.count)
    }
}

final class VideoEpisodeInfoPlugin: NSObject, CommonPlayerPlugin {
    var onSelect: ((Int) -> Void)?
    var onSelectSeason: ((Int) -> Void)?
    private let infoViewController: VideoEpisodeInfoViewController
    private weak var playerVC: AVPlayerViewController?
    private var seasonsTask: Task<Void, Never>?

    init(sequenceProvider: VideoSequenceProvider, currentPlayInfo: PlayInfo) {
        infoViewController = VideoEpisodeInfoViewController(episodes: MainActor.assumeIsolated { sequenceProvider.playSeq },
                                                            currentKey: currentPlayInfo.sequenceKey)
        super.init()
        infoViewController.onSelect = { [weak self] index in self?.onSelect?(index) }
        infoViewController.onSelectSeason = { [weak self] id in self?.onSelectSeason?(id) }
        if let seasonId = currentPlayInfo.seasonId, seasonId > 0 {
            seasonsTask = Task { [weak self] in
                guard let info = try? await WebRequest.requestBangumiInfo(seasonID: seasonId),
                      !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    self?.infoViewController.updateSeasons(info.seasons ?? [], selected: seasonId)
                }
            }
        }
    }

    deinit { seasonsTask?.cancel() }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
        var controllers = playerVC.customInfoViewControllers.filter { $0.title != "视频选集" }
        controllers.append(infoViewController)
        playerVC.customInfoViewControllers = sortedVideoInfoControllers(controllers)
    }

    func playerDidDismiss(playerVC: AVPlayerViewController) { removeInfoViewController() }
    func playerWillCleanUp(playerVC: AVPlayerViewController) { removeInfoViewController() }

    private func removeInfoViewController() {
        seasonsTask?.cancel()
        seasonsTask = nil
        playerVC?.customInfoViewControllers.removeAll { $0 === infoViewController }
    }
}


@MainActor
private final class PlayerCommentsState: ObservableObject {
    @Published var replies: [Replys.Reply] = []
}

private struct PlayerCommentsView: View {
    @ObservedObject var state: PlayerCommentsState
    let onSelect: (Replys.Reply) -> Void

    var body: some View {
        CommentListView(replies: state.replies, onSelect: onSelect, compact: true)
    }
}

private final class VideoPlayerCommentsInfoViewController: UIViewController {
    private let aid: Int
    private let state = PlayerCommentsState()
    private lazy var host = UIHostingController(rootView: PlayerCommentsView(state: state) { [weak self] reply in
        guard let self else { return }
        self.present(ReplyDetailViewController(reply: reply, aid: self.aid), animated: true)
    })

    init(aid: Int) {
        self.aid = aid
        super.init(nibName: nil, bundle: nil)
        title = "评论"
        preferredContentSize = CGSize(width: 0, height: 280)
        WebRequest.requestReplys(aid: aid) { [weak self] result in
            self?.state.replies = result.replies ?? []
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(host)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }
}
