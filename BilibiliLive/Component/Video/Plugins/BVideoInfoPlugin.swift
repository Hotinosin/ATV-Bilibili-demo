//
//  BVideoInfoPlugin.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/5/25.
//

import AVKit
import Kingfisher
import SwiftUI

class BVideoInfoPlugin: NSObject, CommonPlayerPlugin {
    let title: String?
    let subTitle: String?
    let desp: String?
    let pic: URL?
    let viewPoints: [PlayerInfo.ViewPoint]?
    private weak var configuredItem: AVPlayerItem?
    private weak var playerVC: AVPlayerViewController?
    private var metadataTask: Task<Void, Never>?
    private var audioFormatLabel: String?
    private let audioBadge = UIView()
    private let audioBadgeLabel = UILabel()
    private let qualityBadge = UIView()
    private let qualityBadgeLabel = UILabel()
    private let videoFormatBadge = UILabel()
    private let formatBadges = UIStackView()
    private var resolutionObservation: NSKeyValueObservation?

    private func installAudioBadge(container: UIView) {
        guard audioBadge.superview == nil else { return }
        audioBadge.isUserInteractionEnabled = false
        audioBadge.backgroundColor = UIColor(red: 0.96, green: 0.79, blue: 0.35, alpha: 1)
        audioBadge.layer.cornerRadius = 8
        audioBadge.isHidden = audioFormatLabel == nil
        audioBadgeLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        audioBadgeLabel.textColor = UIColor(white: 0.12, alpha: 1)
        audioBadgeLabel.text = audioFormatLabel
        audioBadge.translatesAutoresizingMaskIntoConstraints = false
        audioBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        formatBadges.axis = .horizontal
        formatBadges.spacing = 10
        formatBadges.isUserInteractionEnabled = false
        formatBadges.translatesAutoresizingMaskIntoConstraints = false
        qualityBadge.backgroundColor = UIColor(white: 0.2, alpha: 1)
        qualityBadge.layer.cornerRadius = 8
        qualityBadge.isHidden = true
        qualityBadgeLabel.font = audioBadgeLabel.font
        qualityBadgeLabel.textColor = .white
        qualityBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        qualityBadge.addSubview(qualityBadgeLabel)
        formatBadges.addArrangedSubview(qualityBadge)
        videoFormatBadge.font = audioBadgeLabel.font
        videoFormatBadge.textColor = .white
        videoFormatBadge.backgroundColor = UIColor(white: 0.2, alpha: 1)
        videoFormatBadge.layer.cornerRadius = 8
        videoFormatBadge.clipsToBounds = true
        videoFormatBadge.isHidden = true
        formatBadges.addArrangedSubview(videoFormatBadge)
        formatBadges.addArrangedSubview(audioBadge)
        container.addSubview(formatBadges)
        audioBadge.addSubview(audioBadgeLabel)
        // AVKit exposes visibility, but not the system transport buttons' layout anchors.
        NSLayoutConstraint.activate([
            formatBadges.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -80),
            formatBadges.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -60),
            qualityBadgeLabel.leadingAnchor.constraint(equalTo: qualityBadge.leadingAnchor, constant: 12),
            qualityBadgeLabel.trailingAnchor.constraint(equalTo: qualityBadge.trailingAnchor, constant: -12),
            qualityBadgeLabel.topAnchor.constraint(equalTo: qualityBadge.topAnchor, constant: 6),
            qualityBadgeLabel.bottomAnchor.constraint(equalTo: qualityBadge.bottomAnchor, constant: -6),
            audioBadgeLabel.leadingAnchor.constraint(equalTo: audioBadge.leadingAnchor, constant: 12),
            audioBadgeLabel.trailingAnchor.constraint(equalTo: audioBadge.trailingAnchor, constant: -12),
            audioBadgeLabel.topAnchor.constraint(equalTo: audioBadge.topAnchor, constant: 6),
            audioBadgeLabel.bottomAnchor.constraint(equalTo: audioBadge.bottomAnchor, constant: -6),
        ])
    }

    func transportBarVisibilityDidChange(_ visible: Bool) {
        formatBadges.alpha = visible ? 1 : 0
        if visible, let view = playerVC?.view {
            resizePlaybackTitle(in: view)
        }
    }

    private func resizePlaybackTitle(in view: UIView) {
        if let label = view as? UILabel, let title, !title.isEmpty,
           label.text == title, label.font.pointSize > 44 {
            label.font = label.font.withSize(44)
        }
        for child in view.subviews { resizePlaybackTitle(in: child) }
    }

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
        // Keep the badge above AVKit's transport-bar dimming layer.
        if let container = playerVC.parent?.view {
            installAudioBadge(container: container)
        }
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

    func playerItemDidChange(playerItem: AVPlayerItem) {
        guard let player = playerVC?.player, player.currentItem === playerItem else { return }
        updatePlayerInfo(player: player)
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        metadataTask?.cancel()
        metadataTask = nil
        configuredItem = nil
        resolutionObservation = nil
        formatBadges.removeFromSuperview()
        self.playerVC = nil
    }

    deinit { metadataTask?.cancel() }

    func updateAudioFormat(_ label: String?) {
        guard audioFormatLabel != label else { return }
        Logger.debug("[audio-status] format=\(label ?? "standard")")
        audioFormatLabel = label
        audioBadgeLabel.text = label
        audioBadge.isHidden = label == nil
    }

    func updateVideoFormat(_ label: String?) {
        videoFormatBadge.text = label.map { "  \($0)  " }
        videoFormatBadge.isHidden = label == nil
    }

    private func updatePlayerInfo(player: AVPlayer) {
        guard let item = player.currentItem, configuredItem !== item else { return }
        configuredItem = item
        qualityBadge.isHidden = true
        resolutionObservation = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
            let size = item.presentationSize
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.configuredItem === item else { return }
                let label = Self.resolutionLabel(width: size.width, height: size.height)
                self.qualityBadgeLabel.text = label
                self.qualityBadge.isHidden = label == nil
            }
        }
        updateAudioFormat(nil)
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

    static func resolutionLabel(width: CGFloat, height: CGFloat) -> String? {
        let pixels = min(width, height)
        guard pixels.isFinite, pixels > 0 else { return nil }
        let resolution = [360, 480, 720, 1080, 1440, 2160, 4320].first { pixels <= CGFloat($0) } ?? Int(pixels.rounded())
        return "\(resolution)p"
    }

    private func updatePlayerCharpter(viewPoints: [PlayerInfo.ViewPoint], player: AVPlayer) async {
        guard !Task.isCancelled, let playerItem = player.currentItem else { return }
        let viewPoints = viewPoints.filter {
            $0.from.isFinite && $0.to.isFinite && $0.from >= 0 && $0.to > $0.from
        }.sorted { $0.from < $1.from }
        guard !viewPoints.isEmpty else {
            playerItem.navigationMarkerGroups = []
            return
        }
        // Make chapters selectable before their optional artwork finishes downloading.
        playerItem.navigationMarkerGroups = [AVNavigationMarkersGroup(
            title: nil, timedNavigationMarkers: viewPoints.map { convertTimedMetadataGroup(viewPoint: $0) }
        )]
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

@MainActor final class OnlineCountState: ObservableObject {
    @Published var text: String?
}

struct OnlineCountView: View {
    @ObservedObject var state: OnlineCountState
    var body: some View {
        Text(state.text ?? "")
            .font(.system(size: 20))
            .foregroundStyle(.white.opacity(0.85))
            .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityIdentifier("player.onlineCount")
    }
}

final class VideoOnlineCountPlugin: NSObject, CommonPlayerPlugin {
    private let aid: Int
    private let cid: Int
    private let displayState = OnlineCountState()
    private var host: UIHostingController<OnlineCountView>?
    private var refreshTask: Task<Void, Never>?

    init(aid: Int, cid: Int) {
        self.aid = aid
        self.cid = cid
        super.init()
    }

    func addViewToPlayerOverlay(container: UIView) {
        guard host == nil else { return }
        let host = UIHostingController(rootView: OnlineCountView(state: displayState))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        var responder: UIResponder? = container
        while let current = responder, !(current is UIViewController) { responder = current.next }
        let owner = responder as? UIViewController
        owner?.addChild(host)
        container.addSubview(host.view)
        host.view.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(20)
            make.trailing.equalToSuperview().offset(-20)
            make.bottom.equalToSuperview().offset(-20)
            make.height.equalTo(28)
        }
        host.didMove(toParent: owner)
        self.host = host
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
                    self?.displayState.text = response.show_switch.total && !response.total.isEmpty
                        ? "\(response.total) 人同时在看" : nil
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.displayState.text = nil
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
        host?.willMove(toParent: nil)
        host?.view.removeFromSuperview()
        host?.removeFromParent()
        host = nil
        displayState.text = nil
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
