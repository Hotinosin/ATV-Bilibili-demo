#!/usr/bin/env ruby
require 'tempfile'
root = File.expand_path('..', __dir__)
settings = File.read("#{root}/BilibiliLive/Component/Settings.swift")
quality_types = settings[/enum MediaQualityEnum:.*?(?=enum VideoCodecPreference:)/m]
Tempfile.create(['quality-preference', '.swift']) do |file|
  file.write "import Foundation\n#{quality_types}\n"
  file.write <<~SWIFT
    let ids = [16, 32, 64, 74, 80, 112, 116, 120, 125, 126, 127]
    let choices = ids.sorted(by: >).compactMap { id in
        MediaQualityEnum.allCases.first { $0 != .highest && $0.qn == id }
    }
    assert(choices.map(\\.qn) == ids.sorted(by: >))
    for choice in choices {
        let data = try! JSONEncoder().encode(choice)
        assert(try! JSONDecoder().decode(MediaQualityEnum.self, from: data) == choice)
    }
    assert(MediaQualityEnum.quality_1080p.qn == 116)
  SWIFT
  file.flush
  abort 'Quality preference checks failed' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
codec = settings[/enum VideoCodecPreference:.*?\n\}/m]
abort 'Missing persisted codec preference' unless codec && settings.include?('Settings.videoCodecPreference')
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
selection = loader[/extension VideoPlayURLInfo\.DashInfo \{.*?^\}/m]
abort 'Missing shared stream selection' unless selection
cdn_selection = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift")
abort 'Playback and CDN probes must share stream selection' unless [loader, cdn_selection].all? { |source| source.include?('info.dash.preferredVideo(maxQuality: maxQuality, streamIndex: streamIndex)') }
Tempfile.create(['codec-preference', '.swift']) do |file|
  file.write "import Foundation\n#{quality_types}\n#{codec}\n"
  file.write <<~SWIFT
    assert(VideoCodecPreference.avc.matches("avc1.640033"))
    assert(VideoCodecPreference.avc.matches("avc3.640033"))
    assert(!VideoCodecPreference.avc.matches("av01.0.08M.08"))
    assert(VideoCodecPreference.hevc.matches("hvc1.2.4.L153"))
    assert(VideoCodecPreference.hevc.matches("dvh1.08.07"))
    assert(VideoCodecPreference.av1.matches("av01.0.08M.08"))
    assert(!VideoCodecPreference.av1.matches("hev1.2.4.L153"))
    enum Settings {
        static var videoCodecPreference = VideoCodecPreference.automatic
        static var mediaQuality = MediaQualityEnum.highest
        static var disableAV1 = false
    }
    enum VideoPlayURLInfo {
        struct DashInfo {
            struct DashMediaInfo: Equatable { let id: Int; let codecs: String; var bandwidth: Int = 1 }
            let video: [DashMediaInfo]
        }
    }
    typealias Stream = VideoPlayURLInfo.DashInfo.DashMediaInfo
    #{selection}
    func select(_ input: [Stream]) -> [Stream] {
        Settings.videoCodecPreference.select(from: input, codec: { $0.codecs })
    }
    let streams = [Stream(id: 120, codecs: "hvc1"), Stream(id: 80, codecs: "avc1"), Stream(id: 80, codecs: "av01")]
    Settings.videoCodecPreference = .avc
    assert(select(streams).map(\\.codecs) == ["avc1"])
    Settings.videoCodecPreference = .av1
    assert(select(streams).map(\\.codecs) == ["av01"])
    Settings.videoCodecPreference = .hevc
    assert(select(streams).map(\\.codecs) == ["hvc1"])
    Settings.videoCodecPreference = .automatic
    assert(select(streams).count == 3)
    assert(select([]).isEmpty)
    func fixed(_ input: [Stream]) -> [Stream] {
        VideoPlayURLInfo.DashInfo(video: input).preferredVideo().map { [$0] } ?? []
    }
    assert(fixed(streams).map(\\.id) == [120])
    Settings.mediaQuality = .quality_1080p_standard
    assert(fixed(streams).map(\\.id) == [80])
    Settings.videoCodecPreference = .hevc
    assert(fixed(streams).map(\\.codecs) == ["avc1"], "HEVC above the quality ceiling must not hide playable AVC")
    Settings.mediaQuality = .highest
    assert(fixed(streams).map(\\.codecs) == ["hvc1"])
    assert(fixed([]).isEmpty)
    let dash = VideoPlayURLInfo.DashInfo(video: streams)
    assert(dash.preferredVideo(maxQuality: 80)?.codecs == "avc1", "exact quality must also allow codec fallback")
    assert(dash.preferredVideo(maxQuality: 125) == nil, "an unavailable manual quality must not play an unrelated stream")
    Settings.mediaQuality = .quality_480p
    assert(dash.preferredVideo(streamIndex: 0)?.codecs == "hvc1", "manual stream overrides saved preferences")
    assert(dash.preferredVideo(streamIndex: -1) == nil)
    assert(dash.preferredVideo(streamIndex: 99) == nil)
    Settings.mediaQuality = .quality_1080p_standard
    Settings.videoCodecPreference = .av1
    Settings.disableAV1 = true
    assert(fixed(streams).map(\\.codecs) == ["avc1"], "disabled AV1 falls back to AVC")
    assert(dash.preferredVideo(maxQuality: 80, streamIndex: 2)?.codecs == "avc1")
    assert(fixed([Stream(id: 80, codecs: "av01")]).isEmpty, "never re-enable forbidden AV1")
    let sameCodec = [Stream(id: 80, codecs: "avc1", bandwidth: 100), Stream(id: 80, codecs: "avc1", bandwidth: 200)]
    assert(fixed(sameCodec).first?.bandwidth == 200)
    // Public playurl response for BV1sP4A6HE5c, without account privileges.
    let reportedVideo = [Stream(id: 32, codecs: "avc1.64001F", bandwidth: 416292), Stream(id: 16, codecs: "avc1.64001E", bandwidth: 264846)]
    for preference in VideoCodecPreference.allCases {
        Settings.videoCodecPreference = preference
        assert(fixed(reportedVideo).first?.id == 32, "returned AVC must play regardless of saved codec preference")
    }
  SWIFT
  file.flush
  abort 'Codec checks failed' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
speed = File.read("#{root}/BilibiliLive/Component/Player/Plugins/SpeedChangerPlugin.swift")
abort 'Speed selection must persist' unless speed.include?('Settings.mediaPlayerSpeed = playSpeed')
abort 'Duplicate system speed control must be hidden' unless speed.include?('playerVC.speeds = []')
playlist = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayListPlugin.swift")
abort 'Loop belongs in video menu' unless playlist.include?('rawValue: "video"')
abort 'Redundant detail action remains' if playlist.include?('查看详情')
%w[Component/Player/Plugins/DanmuViewPlugin.swift Component/Player/Plugins/SpeedChangerPlugin.swift Component/Video/Plugins/BVideoQualityPlugin.swift].each do |path|
  source = File.read("#{root}/BilibiliLive/#{path}")
  abort "Native submenus required: #{path}" if source.include?('presentPlaybackChoices')
  abort "Single-selection submenu missing: #{path}" unless source.include?('.singleSelection')
end
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
abort 'All audio streams must be exposed' unless loader.include?('for audio in audios') && loader.include?('Hi-Res FLAC')
puts 'Player preference checks passed'
quality = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoQualityPlugin.swift")
abort 'Default playback must expose a single fixed video stream, not adaptive fallbacks' unless loader.include?('streamIndex: streamIndex).map { [$0] } ?? []') && !loader.include?('fallbackVideos') && !loader.include?('emergencyVideos') && loader.include?('guard !videos.isEmpty')
abort 'Preferences must use available stream qualities/codecs' unless quality.include?('sortedQualityIds.compactMap') && quality.include?('availableQualities.contains { codec.matches($0.codec) }') && quality.include?('groupedQualities[quality.qn]')
abort 'AV1 actions must update in place' unless quality.include?('action.attributes.insert(.hidden)') && quality.include?('action.attributes.remove(.hidden)')
abort 'Both AV1 preference and stream actions must be tracked' unless quality.scan('av1Actions.append(action)').count == 2
abort 'AV1 toggle must preserve the open menu' unless quality.include?('updateAV1MenuVisibility()') && quality.include?('.keepsMenuPresented')
presentation = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
abort 'Settings must refresh shared preference labels on return' unless presentation.include?('.onAppear { revision &+= 1 }')
