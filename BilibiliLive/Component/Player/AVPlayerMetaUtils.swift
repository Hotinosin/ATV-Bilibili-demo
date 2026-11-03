//
//  AVPlayerMetaUtils.swift
//  BilibiliLive
//
//  Created by yicheng on 2024/6/6.
//

import AVKit
import AudioToolbox
import Kingfisher
import MediaPlayer

enum AVPlayerMetaUtils {
    static func audioFormatLabel(for name: String?, mediaSubTypes: [UInt32] = []) -> String? {
        let name = name?.lowercased() ?? ""
        if name.contains("flac") || mediaSubTypes.contains(kAudioFormatFLAC) { return "Hi-Res 无损" }
        if name.contains("atmos") { return "Dolby Atmos" }
        if name.contains("dolby") || name.contains("ec-3") || name.contains("ac-3") ||
            mediaSubTypes.contains(kAudioFormatEnhancedAC3) || mediaSubTypes.contains(kAudioFormatAC3) { return "Dolby Audio" }
        return nil
    }

    @MainActor
    static func setTextInfo(title: String?, subTitle: String?, desp: String?, player: AVPlayer) {
        let desp = desp?.components(separatedBy: "\n").joined(separator: " ")
        let mapping: [AVMetadataIdentifier: Any?] = [
            .commonIdentifierTitle: title,
            .iTunesMetadataTrackSubTitle: subTitle,
            .commonIdentifierDescription: desp,
        ]
        player.currentItem?.externalMetadata = mapping.compactMap { createMetadataItem(for: $0, value: $1) }
    }

    @MainActor
    static func setPlayerInfo(title: String?, subTitle: String?, desp: String?, pic: URL?, player: AVPlayer) async {
        guard let playerItem = player.currentItem else { return }
        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyTitle: title ?? "",
            MPMediaItemPropertyArtist: subTitle ?? "",
        ]

        if let pic = pic,
           let data = try? await KingfisherManager.shared.retrievePNGData(
               url: pic, size: CGSize(width: 640, height: 360)
           ),
           let image = UIImage(data: data),
           let item = createMetadataItem(for: .commonIdentifierArtwork, value: data)
        {
            guard !Task.isCancelled, player.currentItem === playerItem else { return }
            playerItem.externalMetadata.append(item)

            let artwork = makeArtwork(image: image)
            nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
        }

        guard !Task.isCancelled, player.currentItem === playerItem else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    nonisolated static func makeArtwork(image: UIImage) -> MPMediaItemArtwork {
        // MediaPlayer requests artwork on its own background queue.
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    static func createMetadataItem(for identifier: AVMetadataIdentifier, value: Any?) -> AVMetadataItem? {
        if value == nil { return nil }
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as? NSCopying & NSObjectProtocol
        // Specify "und" to indicate an undefined language.
        item.extendedLanguageTag = "und"
        return item.copy() as? AVMetadataItem
    }
}
