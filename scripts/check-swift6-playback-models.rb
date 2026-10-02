require 'open3'

root = File.expand_path('..', __dir__)
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
cache = File.read("#{root}/BilibiliLive/Component/Video/PlayContextCache.swift")
player = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")
def declaration(source, marker)
  start = source.index(marker) or abort "FAIL: missing #{marker}"
  opening = source.index('{', start)
  depth = 0
  (opening...source.length).each do |index|
    depth += 1 if source[index] == '{'
    depth -= 1 if source[index] == '}'
    return source[start..index] if depth.zero?
  end
  abort "FAIL: incomplete #{marker}"
end
models = %w[VideoDetail SubtitleResp SubtitleData VideoOwner VideoPage PlayerInfo VideoPlayURLInfo SubtitleContent].map {
  |name| declaration(request, "struct #{name}:")
}.join("\n")
swift = <<~SWIFT
  import Foundation
  protocol DisplayData: Hashable {}
  #{models}
  #{declaration(request, "extension URL {\n    func addSchemeIfNeed")}
  #{declaration(cache, 'struct PlayContextKey:')}
  #{declaration(cache, 'struct PlayContextSnapshot:')}
  #{declaration(player, 'struct PlayInfo:')}
  func requireSendable<T: Sendable>(_ type: T.Type) {}
  requireSendable(PlayContextSnapshot.self)
  requireSendable(PlayInfo.self)
  let json = Data(#"{"last_play_time":12000,"last_play_cid":9,"view_points":[{"type":1,"from":0,"to":10,"content":"Chapter","imgUrl":"https://example.com/chapter"}]}"#.utf8)
  let original = try JSONDecoder().decode(PlayerInfo.self, from: json)
  var chapters = original.view_points!
  chapters[0].imageData = Data([1, 2, 3])
  assert(original.view_points![0].imageData == nil)
  assert(original.playTimeInSecond == 12)
  let encoded = try JSONEncoder().encode(chapters[0])
  let restored = try JSONDecoder().decode(PlayerInfo.ViewPoint.self, from: encoded)
  assert(restored.content == "Chapter" && restored.imageData == nil)
  let clip = try JSONDecoder().decode(VideoPlayURLInfo.ClipInfo.self, from: Data(#"{"start":1,"end":10,"clipType":"CLIP_TYPE_OP","skipped":true}"#.utf8))
  assert(clip.customText == "跳过片头" && clip.end == 10)
  let info = PlayInfo(aid: 1, cid: 9)
  var changed = info
  changed.cid = 10
  assert(info.contextKey.cid == 9 && changed.contextKey.cid == 10)
  print("PASS: actual Swift 6 playback model graph, decoding and independent chapter/play-info values")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: playback model concurrency regression' unless status.success?
