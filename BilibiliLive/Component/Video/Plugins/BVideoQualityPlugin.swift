//
//  BVideoQualityPlugin.swift
//  BilibiliLive
//  ## [2026-12-30]
//  - Show video stream metadata and check the actual installed stream.
//

import AVKit

class BVideoQualityPlugin: NSObject, CommonPlayerPlugin {
    private weak var playerVC: AVPlayerViewController?
    private weak var playerItem: AVPlayerItem?
    private var audioGroup: AVMediaSelectionGroup?
    private var audioStreamNames: [AVMediaSelectionOption: String] = [:]
    private var audioLoadTask: Task<Void, Never>?
    private var audioSelectionObserver: NSObjectProtocol?
    private var audioStreamActions: [(AVMediaSelectionOption, UIAction)] = []
    private var audioPreferenceActions: [UIAction] = []
    private var av1Actions: [UIAction] = []
    private let playData: PlayerDetailData
    private var availableQualities: [QualityOption] = []
    private var currentStreamIndex: Int?
    private var onQualityChange: ((Int, Int?) -> Void)? // (qualityId, streamIndex)
    var onContinuousPlayChange: ((Bool) -> Void)?
    var onAudioFormatChange: ((String?) -> Void)?

    struct QualityOption {
        let id: Int
        let groupName: String
        let name: String
        let description: String
        let bandwidth: Int // 该流的码率（bps）
        let codec: String // 编码格式（如 avc1, hev1）
        let streamIndex: Int? // 在 dash.video 数组中的索引（用于精确定位流）
    }

    init(detailData: PlayerDetailData, onQualityChange: @escaping (Int, Int?) -> Void) {
        playData = detailData
        self.onQualityChange = onQualityChange
        super.init()

        // 从 VideoPlayURLInfo 中提取可用画质
        extractAvailableQualities()
    }

    func playerDidLoad(playerVC: AVPlayerViewController) {
        self.playerVC = playerVC
    }

    func playerDidChange(player: AVPlayer) {
        if let item = player.currentItem { playerItemDidChange(playerItem: item) }
    }

    func setInstalledStream(_ stream: VideoPlayURLInfo.DashInfo.DashMediaInfo?) {
        currentStreamIndex = stream.flatMap { playData.videoPlayURLInfo.dash.video.firstIndex(of: $0) }
    }

    func playerItemDidChange(playerItem: AVPlayerItem) {
        clearAudioSelection()
        self.playerItem = playerItem
        audioSelectionObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: playerItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateAudioSelectionState() }
        }
        audioLoadTask = Task { @MainActor [weak self, weak playerItem] in
            guard let playerItem else { return }
            do {
                let group = try await playerItem.asset.loadMediaSelectionGroup(for: .audible)
                var names: [AVMediaSelectionOption: String] = [:]
                for option in group?.options ?? [] {
                    // HLS displayName may contain only the localized language, not the stream format.
                    if let title = option.commonMetadata.first(where: { $0.commonKey == .commonKeyTitle }),
                       let name = try? await title.load(.stringValue), !name.isEmpty {
                        names[option] = name
                    }
                    try Task.checkCancellation()
                }
                guard !Task.isCancelled, let self, self.playerItem === playerItem else { return }
                audioGroup = group
                audioStreamNames = names
                audioLoadTask = nil
                applyPreferredAudio()
                refreshMenus()
            } catch {
                guard !Task.isCancelled, let self, self.playerItem === playerItem else { return }
                audioLoadTask = nil
                Logger.warn("[audio-menu] unable to load audio streams: \(error)")
                refreshMenus()
            }
        }
    }

    private func refreshMenus() {
        (playerVC?.parent as? CommonPlayerViewController)?.updateMenus()
    }

    private func clearAudioSelection() {
        audioLoadTask?.cancel()
        audioLoadTask = nil
        if let audioSelectionObserver { NotificationCenter.default.removeObserver(audioSelectionObserver) }
        audioSelectionObserver = nil
        audioGroup = nil
        audioStreamNames.removeAll()
        audioStreamActions.removeAll()
        audioPreferenceActions.removeAll()
        av1Actions.removeAll()
        playerItem = nil
        onAudioFormatChange?(nil)
    }

    private func updateAudioSelectionState() {
        guard let item = playerItem, let group = audioGroup else { return }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        onAudioFormatChange?(AVPlayerMetaUtils.audioFormatLabel(for: selected.map { audioStreamName($0) },
            mediaSubTypes: selected?.mediaSubTypes.map(\.uint32Value) ?? []))
        for (option, action) in audioStreamActions {
            action.state = selected == option ? .on : .off
        }
    }

    private func audioStreamName(_ option: AVMediaSelectionOption) -> String {
        audioStreamNames[option] ?? option.displayName
    }

    func playerWillCleanUp(playerVC: AVPlayerViewController) {
        clearAudioSelection()
        self.playerVC = nil
    }

    isolated deinit { clearAudioSelection() }

    private func applyPreferredAudio() {
        let order = Settings.audioPreferences
        guard let item = playerItem, let group = audioGroup,
              let option = group.options.enumerated().min(by: {
                  let left = AudioPreference.rank(audioStreamName($0.element), order: order)
                  let right = AudioPreference.rank(audioStreamName($1.element), order: order)
                  return left == right ? $0.offset < $1.offset : left < right
              })?.element else { return }
        item.select(option, in: group)
        updateAudioSelectionState()
    }

    private var orderedAudioPreferences: [AudioPreference] {
        let order = Settings.audioPreferences
        return order + AudioPreference.allCases.filter { !order.contains($0) }
    }

    private func updateAudioPreferenceActions() {
        for (action, preference) in zip(audioPreferenceActions, orderedAudioPreferences) {
            action.title = preference.title
            action.state = Settings.audioPreferences.contains(preference) ? .on : .off
        }
    }

    private func audioMenu() -> UIMenu {
        let order = Settings.audioPreferences
        let preferences = orderedAudioPreferences.enumerated().map { index, preference in
            UIAction(title: preference.title, attributes: [.keepsMenuPresented], state: order.contains(preference) ? .on : .off) { [weak self] _ in
                guard let self else { return }
                let preference = orderedAudioPreferences[index]
                var order = Settings.audioPreferences
                AudioPreference.toggle(preference, in: &order)
                Settings.audioPreferences = order
                updateAudioPreferenceActions()
                applyPreferredAudio()
            }
        }
        audioPreferenceActions = preferences
        audioStreamActions.removeAll()
        let streams: [UIMenuElement]
        if let item = playerItem, let group = audioGroup, !group.options.isEmpty {
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            streams = group.options.map { option in
                let action = UIAction(title: audioStreamName(option), attributes: [.keepsMenuPresented], state: selected == option ? .on : .off) { [weak self, weak item] _ in
                    item?.select(option, in: group)
                    self?.updateAudioSelectionState()
                }
                audioStreamActions.append((option, action))
                return action
            }
        } else {
            streams = [UIAction(title: audioLoadTask == nil ? "无可选音频流" : "正在加载音频流…", attributes: .disabled) { _ in }]
        }
        let preferenceMenu = UIMenu(title: "音频偏好", children: preferences)
        preferenceMenu.subtitle = "按勾选顺序播放，不可用时自动回退。"
        return UIMenu(title: "音频", options: [.displayInline], children: [
            preferenceMenu,
            UIMenu(title: "手动选择当前音频流", options: [.singleSelection], children: streams)
        ])
    }

    private func progressMenu() -> UIMenu {
        let resume = UIAction(title: "从上次退出的位置继续播放", state: Settings.continuePlay ? .on : .off) { [weak self] _ in
            Settings.continuePlay.toggle()
            self?.refreshMenus()
        }
        let skip = UIAction(title: "自动跳过片头片尾", state: Settings.autoSkip ? .on : .off) { [weak self] _ in
            Settings.autoSkip.toggle()
            self?.refreshMenus()
        }
        let continuous = UIAction(title: "合集续播", state: Settings.continouslyPlay ? .on : .off) { [weak self] _ in
            Settings.continouslyPlay.toggle()
            self?.onContinuousPlayChange?(Settings.continouslyPlay)
            self?.refreshMenus()
        }
        let sponsor = UIMenu(title: "空降助手广告屏蔽（下个视频生效）", options: [.singleSelection], children: SponsorBlockType.allCases.map { mode in
            UIAction(title: mode.title, state: Settings.enableSponsorBlock == mode ? .on : .off) { [weak self] _ in
                Settings.enableSponsorBlock = mode
                self?.refreshMenus()
            }
        })
        return UIMenu(title: "进度控制", children: [resume, skip, continuous, sponsor])
    }

    private func extractAvailableQualities() {
        let supportFormats = playData.videoPlayURLInfo.support_formats
        let videoStreams = playData.videoPlayURLInfo.dash.video

        // 为每个视频流创建一个 QualityOption
        availableQualities = videoStreams.enumerated().map { index, stream in
            // 尝试从 support_formats 中找到该画质的描述信息
            let format = supportFormats.first { $0.quality == stream.id }
            let baseName = format?.new_description ?? "画质 \(stream.id)"

            // 提取编码类型（avc1 -> AVC, hev1 -> HEVC）
            let codecType: String
            if stream.codecs.starts(with: "avc") {
                codecType = "AVC"
            } else if stream.codecs.starts(with: "hev") || stream.codecs.starts(with: "hvc") {
                codecType = "HEVC"
            } else {
                codecType = String(stream.codecs.prefix(4))
            }

            // 构建完整的名称：画质名称 (编码, 码率)
            let mbps = Double(stream.bandwidth) / 1_000_000.0
            let resolution = stream.height.flatMap { $0 > 0 ? "\($0)p" : nil }
            let range = StreamMenuLabels.dynamicRange(dolby: stream.id == 126, hdr: stream.id == 125)
            let metadata = [resolution, StreamMenuLabels.frameRate(stream.frame_rate), range, codecType,
                            String(format: "%.1f Mbps", mbps)].compactMap { $0 }
            let fullName = [baseName] + metadata.filter { !baseName.localizedCaseInsensitiveContains($0) }

            return QualityOption(
                id: stream.id,
                groupName: baseName,
                name: fullName.joined(separator: " · "),
                description: format?.display_desc ?? "",
                bandwidth: stream.bandwidth,
                codec: stream.codecs,
                streamIndex: index
            )
        }

        // 按画质 ID 降序排序，同画质按码率降序排序
        availableQualities.sort {
            if $0.id != $1.id {
                return $0.id > $1.id
            } else {
                return $0.bandwidth > $1.bandwidth
            }
        }

    }

    private func mediaSections(videoChildren: [UIMenuElement]) -> [UIMenuElement] {
        extractAvailableQualities()
        av1Actions.removeAll()
        let groupedQualities = Dictionary(grouping: availableQualities, by: { $0.id })
        let sortedQualityIds = groupedQualities.keys.sorted(by: >)

        let preferenceQualities: [MediaQualityEnum] = [.highest] + sortedQualityIds.compactMap { id in
            MediaQualityEnum.allCases.first { $0 != .highest && $0.qn == id }
        }
        let qualityPreference = UIMenu(title: "画质偏好", options: [.singleSelection], children: preferenceQualities.map { quality in
            let name = quality == .highest ? quality.desp : groupedQualities[quality.qn]?.first?.groupName ?? quality.desp
            return UIAction(title: name, attributes: [.keepsMenuPresented], state: Settings.mediaQuality == quality ? .on : .off) { action in
                Settings.mediaQuality = quality
                action.state = .on
            }
        })
        let availableCodecs = VideoCodecPreference.allCases.filter { codec in
            codec == .automatic || availableQualities.contains { codec.matches($0.codec) }
        }
        let codecChoices = UIMenu(title: "", options: [.displayInline, .singleSelection], children: availableCodecs.map { codec in
            let action = UIAction(title: codec.title, attributes: [.keepsMenuPresented], state: Settings.videoCodecPreference == codec ? .on : .off) { action in
                Settings.videoCodecPreference = codec
                action.state = .on
            }
            if codec == .av1 { av1Actions.append(action) }
            return action
        })
        let manual = UIMenu(title: "手动选择当前视频流", children: sortedQualityIds.map { id in
            let streams = groupedQualities[id] ?? []
            let name = streams.first?.groupName ?? "\(id)"
            return UIMenu(title: name, children: streams.map { stream in
                let action = UIAction(title: stream.name, state: currentStreamIndex == stream.streamIndex ? .on : .off) { [weak self] _ in
                    self?.switchQuality(to: stream)
                }
                if stream.codec.lowercased().hasPrefix("av01") { av1Actions.append(action) }
                return action
            })
        })
        updateAV1MenuVisibility()
        let disableAV1 = UIAction(title: "禁用 AV1 编码", attributes: [.keepsMenuPresented], state: Settings.disableAV1 ? .on : .off) { [weak self] action in
            Settings.disableAV1.toggle()
            action.state = Settings.disableAV1 ? .on : .off
            self?.updateAV1MenuVisibility()
        }
        let codecRestrictions = UIMenu(title: "", options: [.displayInline], children: [disableAV1])
        let codecPreference = UIMenu(title: "编码偏好", children: [codecChoices, codecRestrictions])
        let videoGroup = UIMenu(title: "视频", options: [.displayInline], children: [qualityPreference, codecPreference] + videoChildren + [manual])
        return [videoGroup, audioMenu()]
    }

    private func updateAV1MenuVisibility() {
        for action in av1Actions {
            if Settings.disableAV1 { action.attributes.insert(.hidden) }
            else { action.attributes.remove(.hidden) }
        }
    }

    func addMenuItems(current: inout [UIMenuElement]) -> [UIMenuElement] {
        if let index = current.firstIndex(where: { ($0 as? UIMenu)?.identifier.rawValue == "video" }),
           let video = current[index] as? UIMenu {
            current[index] = video.replacingChildren(mediaSections(videoChildren: video.children))
        }
        if let index = current.firstIndex(where: { ($0 as? UIMenu)?.identifier.rawValue == "setting" }),
           let setting = current[index] as? UIMenu {
            current[index] = setting.replacingChildren(setting.children + [progressMenu()])
        }
        return []
    }

    private func switchQuality(to quality: QualityOption) {
        onQualityChange?(quality.id, quality.streamIndex)
    }
}
