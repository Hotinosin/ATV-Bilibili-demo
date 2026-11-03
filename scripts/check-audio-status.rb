#!/usr/bin/env ruby
require 'tempfile'
root = File.expand_path('..', __dir__)
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
regular_request = request[/    static func requestPlayUrl\(.*?(?=    static func requestPcgPlayUrl)/m]
abort 'FAIL: ordinary video requests must forward multi-audio and 4K capabilities' unless regular_request&.include?('parameters["support_multi_audio"] = true') && regular_request.include?('parameters["fourk"] = 1')
utils = File.read("#{root}/BilibiliLive/Component/Player/AVPlayerMetaUtils.swift")
label = utils[/    static func audioFormatLabel\(.*?\n    \}/m]
abort 'FAIL: actual-audio status helper missing' unless label
Tempfile.create(['audio-status', '.swift']) do |file|
  file.write "import Foundation\nimport AudioToolbox\nenum AVPlayerMetaUtils {\n#{label}\n}\n"
  file.write <<~SWIFT
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "Hi-Res FLAC (900 kbps)") == "Hi-Res 无损")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "Dolby Audio (384 kbps)") == "Dolby Audio")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "ec-3") == "Dolby Audio")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "Dolby Atmos") == "Dolby Atmos")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "中文", mediaSubTypes: [kAudioFormatFLAC]) == "Hi-Res 无损")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "中文", mediaSubTypes: [kAudioFormatEnhancedAC3]) == "Dolby Audio")
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "中文", mediaSubTypes: [kAudioFormatMPEG4AAC]) == nil)
    assert(AVPlayerMetaUtils.audioFormatLabel(for: "AAC (128 kbps)") == nil)
    assert(AVPlayerMetaUtils.audioFormatLabel(for: nil) == nil)
  SWIFT
  file.flush
  abort 'FAIL: audio labels' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
quality = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoQualityPlugin.swift")
audio_name = quality[/    private func audioStreamName\(.*?\n    \}/m]
abort 'FAIL: localized audio display names must resolve the HLS title metadata' unless audio_name
abort 'FAIL: HLS titles must load asynchronously before audio selection' unless quality.include?('await title.load(.stringValue)') && quality.include?('audioStreamNames = names') && quality.include?('audioStreamNames.removeAll()')
Tempfile.create(['audio-stream-name', '.swift']) do |file|
  file.write "import Foundation\nstruct AVMediaSelectionOption: Hashable { let displayName: String }\nvar audioStreamNames: [AVMediaSelectionOption: String] = [:]\n#{audio_name.sub('private func', 'func')}\n"
  file.write <<~SWIFT
    let hiRes = AVMediaSelectionOption(displayName: "中文")
    audioStreamNames[hiRes] = "Hi-Res FLAC (1566 kbps)"
    assert(audioStreamName(hiRes) == "Hi-Res FLAC (1566 kbps)")
    assert(audioStreamName(AVMediaSelectionOption(displayName: "AAC (209 kbps)")) == "AAC (209 kbps)")
  SWIFT
  file.flush
  abort 'FAIL: HLS audio title resolution' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
info = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
abort 'FAIL: resolution badge must use dark gray with white text' unless info.include?('qualityBadge.backgroundColor = UIColor(white: 0.2, alpha: 1)') && info.include?('qualityBadgeLabel.textColor = .white')
resolution = info[/    static func resolutionLabel\(.*?\n    \}/m]
abort 'FAIL: resolution helper missing' unless resolution
Tempfile.create(['resolution-status', '.swift']) do |file|
  file.write "import Foundation\nenum Labels {\n#{resolution}\n}\n"
  [[3840, 2160, '2160p'], [1920, 1080, '1080p'], [1920, 800, '1080p'], [1280, 720, '720p'], [854, 480, '480p'], [1080, 1920, '1080p']].each do |width, height, expected|
    file.write "assert(Labels.resolutionLabel(width: #{width}, height: #{height}) == \"#{expected}\")\n"
  end
  file.write "assert(Labels.resolutionLabel(width: 0, height: 0) == nil)\n"
  file.flush
  abort 'FAIL: resolution labels' unless system('swift', '-module-cache-path', '/tmp/atv-player-module-cache', file.path)
end
model = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewModel.swift")
abort 'FAIL: label must come from selected media, not preferred settings' unless quality.include?('mediaSubTypes: selected?.mediaSubTypes.map(\\.uint32Value) ?? []')
abort 'FAIL: initial/default audio must publish status without waiting for a selection notification' unless quality.match?(/private func applyPreferredAudio\(\).*?item.select\(option, in: group\)\s+updateAudioSelectionState\(\)/m)
abort 'FAIL: badge must not modify author metadata' if info.include?('AVPlayerMetaUtils.subtitle(') || info.include?('externalMetadata.removeAll')
abort 'FAIL: badge must be noninteractive and follow controls' unless info.include?('audioBadge.isUserInteractionEnabled = false') && info.include?('func transportBarVisibilityDidChange') && info.include?('formatBadges.alpha = visible ? 1 : 0')
abort 'FAIL: badge must remain above AVKit dimming with opaque contrasting colors' unless info.include?('playerVC.parent?.view') && info.include?('UIColor(red: 0.96, green: 0.79, blue: 0.35, alpha: 1)') && info.include?('UIColor(white: 0.12, alpha: 1)')
abort 'FAIL: badge must stay at bottom right without changing safe-area insets' unless info.include?('container.bottomAnchor, constant: -60') && info.include?('container.trailingAnchor, constant: -80') && !info.include?('container.safeAreaLayoutGuide.bottomAnchor')
host = File.read("#{root}/BilibiliLive/Component/Player/CommonPlayerViewController.swift")
abort 'FAIL: native control visibility must reach plugins' unless host.include?('willTransitionToVisibilityOfTransportBar') && host.include?('transportBarVisibilityDidChange(visible)')
abort 'FAIL: missing callback wiring' unless model.include?('qualitySelector.onAudioFormatChange') && model.include?('infoPlugin?.updateAudioFormat')
puts 'PASS: selected-audio encoding labels, ordinary-audio fallback and independent control-linked badge contracts'
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
abort 'FAIL: HDR labels must follow the loaded stream' unless loader.include?('switch videoInfo.first?.info.id') && loader.include?('case 126: return "杜比视界"') && loader.include?('case 125: return "HDR"') && model.include?('playplugin.onVideoFormatChange') && info.include?('func updateVideoFormat')
