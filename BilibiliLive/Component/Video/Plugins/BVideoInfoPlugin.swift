//
//  BVideoInfoPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit
import Kingfisher

class BVideoInfoPlugin: NSObject, CommonPlayerPlugin {
    let title: String?
    let subTitle: String?
    let desp: String?
    let pic: URL?
    let viewPoints: [PlayerInfo.ViewPoint]?
    private weak var configuredPlayer: AVPlayer?
    private weak var playerVC: AVPlayerViewController?
    private var metadataTask: Task<Void, Never>?

    init(title: String?, subTitle: String?, desp: String?, pic: URL?, viewPoints: [PlayerInfo.ViewPoint]?) {
        self.title = title
        self.subTitle = subTitle
        let description = desp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.desp = description.isEmpty ? "暂无简介" : description
        self.pic = pic
        self.viewPoints = viewPoints
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
        if let player = playerVC.player {
            updatePlayerInfo(player: player)
        }
    }

    func playerWillStart(player: AVPlayer) {
        updatePlayerInfo(player: player)
    }

    func playerDidChange(player: AVPlayer) {
        updatePlayerInfo(player: player)
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        metadataTask?.cancel()
        metadataTask = nil
        configuredPlayer = nil
        self.playerVC = nil
    }

    deinit { metadataTask?.cancel() }

    private func updatePlayerInfo(player: AVPlayer) {
        guard configuredPlayer !== player else { return }
        configuredPlayer = player
        metadataTask?.cancel()
        MainActor.callSafely {
            guard self.playerVC?.player === player else { return }
            AVPlayerMetaUtils.setTextInfo(title: self.title, subTitle: self.subTitle, desp: self.desp, player: player)
            if let playerVC = self.playerVC {
                playerVC.customInfoViewControllers = sortedVideoInfoControllers(playerVC.customInfoViewControllers)
            }
        }
        metadataTask = Task {
            async let info: () = AVPlayerMetaUtils.setPlayerInfo(title: title, subTitle: subTitle, desp: desp, pic: pic, player: player)
            if let viewPoints {
                async let vp: () = updatePlayerCharpter(viewPoints: viewPoints, player: player)
                await vp
            }
            await info
        }
    }

    private func updatePlayerCharpter(viewPoints: [PlayerInfo.ViewPoint], player: AVPlayer) async {
        guard let playerItem = player.currentItem else { return }
        var chapters = viewPoints
        await withTaskGroup(of: (Int, Data?).self) { group in
            var pending = 0
            for (index, viewPoint) in viewPoints.enumerated() {
                guard !Task.isCancelled else { break }
                if pending == 3 {
                    if let (index, data) = await group.next() {
                        chapters[index].imageData = data
                    }
                    pending -= 1
                }
                guard !Task.isCancelled else { break }
                pending += 1
                group.addTask {
                    guard !Task.isCancelled, viewPoint.imageData == nil else {
                        return (index, viewPoint.imageData)
                    }
                    if let pic = viewPoint.imgUrl?.addSchemeIfNeed(),
                       let data = try? await KingfisherManager.shared.retrievePNGData(
                           url: pic, size: CGSize(width: 320, height: 180)
                       ),
                       !Task.isCancelled
                    {
                        return (index, data)
                    }
                    return (index, nil)
                }
            }
            for await (index, data) in group {
                chapters[index].imageData = data
            }
        }

        let metas = chapters.map { convertTimedMetadataGroup(viewPoint: $0) }

        guard !Task.isCancelled else { return }
        MainActor.callSafely {
            guard player.currentItem === playerItem else { return }
            playerItem.navigationMarkerGroups = [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: metas)]
        }
    }

    private func convertTimedMetadataGroup(viewPoint: PlayerInfo.ViewPoint) -> AVTimedMetadataGroup {
        let mapping: [AVMetadataIdentifier: Any?] = [
            .commonIdentifierTitle: viewPoint.content,
        ]
        var metadatas = mapping.compactMap { AVPlayerMetaUtils.createMetadataItem(for: $0, value: $1) }
        let timescale: Int32 = 600
        let cmStartTime = CMTimeMakeWithSeconds(viewPoint.from, preferredTimescale: timescale)
        let cmEndTime = CMTimeMakeWithSeconds(viewPoint.to, preferredTimescale: timescale)
        let timeRange = CMTimeRangeFromTimeToTime(start: cmStartTime, end: cmEndTime)
        if let imageData = viewPoint.imageData,
           let item = AVPlayerMetaUtils.createMetadataItem(for: .commonIdentifierArtwork, value: imageData)
        {
            metadatas.append(item)
        }

        return AVTimedMetadataGroup(items: metadatas, timeRange: timeRange)
    }
}

final class VideoOnlineCountPlugin: NSObject, CommonPlayerPlugin {
    private let aid: Int
    private let cid: Int
    private let label = UILabel()
    private var refreshTask: Task<Void, Never>?

    init(aid: Int, cid: Int) {
        self.aid = aid
        self.cid = cid
        super.init()
    }

    func addViewToPlayerOverlay(container: UIView) {
        label.font = .systemFont(ofSize: 20)
        label.textColor = .white.withAlphaComponent(0.85)
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.8
        label.layer.shadowRadius = 3
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        label.isUserInteractionEnabled = false
        container.addSubview(label)
        label.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(20)
            make.bottom.equalToSuperview().offset(-20)
        }
    }

    func playerWillStart(player: AVPlayer) {
        guard refreshTask == nil, aid > 0, cid > 0 else { return }
        let aid = aid
        let cid = cid
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    let response = try await WebRequest.requestOnlineCount(aid: aid, cid: cid)
                    guard !Task.isCancelled else { return }
                    self?.label.text = response.show_switch.total && !response.total.isEmpty
                        ? "\(response.total) 人同时在看" : nil
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.label.text = nil
                }
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch { return }
            }
        }
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        refreshTask?.cancel()
        refreshTask = nil
        label.removeFromSuperview()
    }

    deinit { refreshTask?.cancel() }
}

extension KingfisherManager {
    @MainActor
    func retrievePNGData(url: URL, size: CGSize) async throws -> Data?
    {
        let cancellation = RequestCancellation()
        let download = ImageDownloadHandle()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: Result<Data?, KingfisherError> = await withCheckedContinuation { continuation in
                download.task = retrieveImage(
                    with: ImageResource(downloadURL: url),
                    options: [.onlyLoadFirstFrame, .processor(DownsamplingImageProcessor(size: size))]
                ) { result in
                    cancellation.finish()
                    continuation.resume(returning: result.map { result in
                        autoreleasepool { result.image.pngData() }
                    })
                }
                cancellation.install {
                    Task { @MainActor in download.task?.cancel() }
                }
            }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            cancellation.cancel()
        }
    }
}

@MainActor
private final class ImageDownloadHandle {
    var task: DownloadTask?
}
