import AVKit
import UIKit

final class VideoCollectionInfoPlugin: NSObject, CommonPlayerPlugin {
    var onSelect: ((PlayInfo) -> Void)?

    private let infoViewController: VideoEpisodeInfoViewController
    private weak var playerVC: AVPlayerViewController?

    init(episodes: [VideoDetail.Info.UgcSeason.UgcVideoInfo], currentAid: Int) {
        let entries = episodes.map { PlayInfo(aid: $0.aid, cid: $0.cid, title: $0.title, coverURL: $0.pic) }
        let currentKey = entries.first { $0.aid == currentAid }?.sequenceKey ?? ""
        infoViewController = VideoEpisodeInfoViewController(episodes: entries, currentKey: currentKey,
                                                           title: "合集")
        super.init()
        infoViewController.onSelect = { [weak self] index in
            guard entries.indices.contains(index), entries[index].aid != currentAid else { return }
            self?.onSelect?(entries[index])
        }
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
        var controllers = playerVC.customInfoViewControllers.filter { $0.title != "合集" }
        controllers.append(infoViewController)
        playerVC.customInfoViewControllers = sortedVideoInfoControllers(controllers)
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        removeInfoViewController()
    }

    func playerDidDismiss(playerVC: AVPlayerViewController) {
        removeInfoViewController()
    }

    private func removeInfoViewController() {
        playerVC?.customInfoViewControllers.removeAll { $0 === infoViewController }
    }
}
