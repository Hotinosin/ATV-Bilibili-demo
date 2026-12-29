# ## [2026-12-30]
# - Verify media labels, bounded danmaku history, and remote gesture routing contracts.

require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
read = ->(path) { File.read(File.join(root, 'BilibiliLive', path)) }
history = read.call('Module/Live/LiveDanmuHistory.swift')[/struct LiveDanmuHistoryEntry:.*?(?=actor LiveDanmuHistoryCache)/m]
live = read.call('Module/Live/LivePlayerViewModel.swift')
payload = live[/struct LiveStreamPayload:.*?(?=extension WebRequest.EndPoint)/m]
models = live[/^struct LiveStream: Codable \{.*\z/m]
labels = read.call('Component/Player/StreamMenuLabels.swift')
player = read.call('Component/Video/VideoPlayerViewController.swift')
base = read.call('Component/Player/CommonPlayerViewController.swift')
loader = read.call('Component/Video/Plugins/BVideoPlayPlugin.swift')
quality = read.call('Component/Video/Plugins/BVideoQualityPlugin.swift')
sponsor = read.call('Request/SponsorBlockRequest.swift')

abort 'FAIL: only immersive full-screen playback can own up/down presses' unless
  player.include?('playMode == .feedFlow && presentingViewController != nil') &&
  player.include?('isPlayingWithHiddenTransportBar') &&
  player.include?('state = .began') && player.include?('feedNavigationTask?.cancel()') &&
  !player.include?('handleDoubleUpTap') && !player.include?('AutoTriggeredInfoAction') &&
  base.include?('!transportBarVisible') && base.include?('playingPipViewController.contains')
abort 'FAIL: selected video stream must come from the installed player' unless
  loader.match?(/onVideoStreamInstalled\?\(delegate.primaryVideoStream\)\s+playerVC.player = player/) &&
  quality.include?('currentStreamIndex == stream.streamIndex')
abort 'FAIL: SponsorBlock endpoint or lookup prefix mismatch' unless
  sponsor.include?('https://bsb.prts.cc/api/skipSegments/') && sponsor.include?('.prefix(4)')

swift = <<~'SWIFT'
  @MainActor func check() throws {
      assert(StreamMenuLabels.frameRate("60000/1001") == "60fps")
      assert(StreamMenuLabels.frameRate("30000/1001") == "30fps")
      assert(StreamMenuLabels.frameRate("120/0") == nil && StreamMenuLabels.frameRate("inf") == nil)
      assert(StreamMenuLabels.frameRate("1e100") == nil)
      assert(StreamMenuLabels.dynamicRange(dolby: true, hdr: true) == "杜比视界")
      assert(StreamMenuLabels.dynamicRange(dolby: false, hdr: false) == nil)
      let json = #"{"g_qn_desc":[{"qn":30000,"desc":"Dolby"}],"stream":[{"protocol_name":"http_hls","format":[{"format_name":"fmp4","codec":[{"url_info":[],"codec_name":"hevc","current_qn":30000,"base_url":"/test","media_info":{"fps":59.94,"height":2160}},{"url_info":[],"codec_name":"avc","current_qn":10000,"base_url":"/other","media_info":{"fps":"30000/1001","height":"unknown"}},{"url_info":[],"codec_name":"avc","current_qn":400,"base_url":"/legacy"}]}]}]}"#
      let result = try JSONDecoder().decode(LiveStreamPayload.self, from: Data(json.utf8))
      let codecs = result.stream[0].format[0].codec
      assert(codecs[0].mediaInfo?.frameRate == "60fps" && codecs[0].mediaInfo?.height == 2160)
      assert(codecs[1].mediaInfo?.frameRate == "30fps" && codecs[1].mediaInfo?.height == nil)
      assert(codecs[2].mediaInfo == nil)
      let malformedDescription = #"{"stream":[],"g_qn_desc":[{"qn":"unknown"}]}"#
      let tolerated = try JSONDecoder().decode(LiveStreamPayload.self, from: Data(malformedDescription.utf8))
      assert(tolerated.g_qn_desc == nil && tolerated.stream.isEmpty)
      let history = LiveDanmuHistory()
      assert(LiveDanmuHistory.broadcastStart("1970-01-01 08:00:01") == 1)
      assert(LiveDanmuHistory.broadcastStart("0000-00-00 00:00:00") == nil)
      let entries = (1...650).map { LiveDanmuHistoryEntry(sender: "user", text: "msg", timestamp: Double($0))! }
      history.merge(Array(entries.reversed()))
      history.merge([entries[500], entries[500]])
      assert(history.entries.count == 500 && history.entries.first?.time == 151 && history.entries.last?.time == 650)
      assert(LiveDanmuHistoryEntry(sender: "", text: " ", timestamp: .nan) == nil)
  }
  try check()
  print("PASS: live metadata decoding, stream labels, selected stream contract, bounded history and gesture gating")
SWIFT

Dir.mktmpdir('atv-upstream-media-') do |tmp|
  contents = ["import Combine\nimport Foundation", labels, payload, models, history, swift].join("\n")
  output, status = Open3.capture2e('xcrun', 'swift', '-swift-version', '6', '-module-cache-path', tmp, '-', stdin_data: contents)
  puts output
  abort 'FAIL: upstream media' unless status.success?
end
