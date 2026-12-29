#!/usr/bin/env ruby
require 'tempfile'

root = File.expand_path('..', __dir__)
loader = File.read(File.join(root, 'BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift'))
plugin = File.read(File.join(root, 'BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift'))
predicate = loader.match(/var isAvc: Bool \{(.*?)\n    \}/m)[1]
settings = File.read(File.join(root, 'BilibiliLive/Component/Settings.swift'))
policy = settings[/enum VideoCodecPreference:.*?\n\}/m]
abort 'Codec preference policy missing' unless policy
[loader, plugin].each do |source|
  abort 'Playback and CDN probing must share codec fallback' unless
    source.include?('info.dash.preferredVideo(maxQuality: maxQuality, streamIndex: streamIndex)')
end
Tempfile.create(['avc-preference', '.swift']) do |file|
  file.write <<~SWIFT
    import Foundation
    #{policy}
    struct Stream {
      let codecs: String
      var isAvc: Bool { #{predicate} }
    }
    assert(Stream(codecs: "avc1.640033").isAvc)
    assert(Stream(codecs: "avc3.640033").isAvc)
    for codec in ["av01.0.08M.08", "hvc1.2.4.L153", "dvh1.08.07"] {
      assert(!Stream(codecs: codec).isAvc)
    }
    let available = ["avc1.640033", "hvc1.2.4.L153", "av01.0.08M.08"]
    for (preference, expected) in [(VideoCodecPreference.avc, available[0]), (.hevc, available[1]), (.av1, available[2])] {
      assert(available.filter { preference.matches($0) } == [expected])
      assert(["unknown"].filter { preference.matches($0) }.isEmpty)
    }
    assert(available.filter { VideoCodecPreference.automatic.matches($0) } == available)
    assert(VideoCodecPreference.hevc.select(from: available, codec: { $0 }) == [available[1]])
    assert(VideoCodecPreference.hevc.select(from: [available[0], available[2]], codec: { $0 }) == [available[0]])
    assert(VideoCodecPreference.hevc.select(from: [available[2]], codec: { $0 }) == [available[2]])
    assert(VideoCodecPreference.avc.select(from: [available[2]], codec: { $0 }) == [available[2]])
    assert(VideoCodecPreference.av1.select(from: [available[0]], codec: { $0 }) == [available[0]])
    assert(VideoCodecPreference.avc.select(from: [available[1]], codec: { $0 }) == [available[1]], "HEVC-only videos must remain playable")
    assert(VideoCodecPreference.hevc.select(from: [String](), codec: { $0 }).isEmpty)
    assert(VideoCodecPreference.automatic.select(from: available, codec: { $0 }) == available)
  SWIFT
  file.flush
  abort 'AVC codec checks failed' unless system('swift', '-module-cache-path', '/tmp/atv-performance-check-cache', file.path)
end
puts 'AVC preference checks passed'
