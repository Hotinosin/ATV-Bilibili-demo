require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
path = "#{root}/BilibiliLive/Component/Video/VideoEpisodeInfoViewController.swift"
abort 'FAIL: production SwiftUI episode selection state missing' unless File.exist?(path)
source = File.read(path)
state = source[/@MainActor final class EpisodeSelectionState:.*?(?=struct EpisodeSelectionPanel:)/m]
abort 'FAIL: production episode state missing' unless state
play = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")
model = play[/struct PlayInfo:.*?(?=enum VideoPlayerMode)/m]
swift = <<~SWIFT
  import Foundation
  import Combine
  struct PlayContextKey { let aid: Int; let cid: Int; let epid: Int; let seasonId: Int }
  #{model}
  #{state}
  @main struct Check {
      @MainActor static func main() {
          let episodes = (0..<10000).map { PlayInfo(aid: 1, cid: $0 + 1, title: "episode \($0)") }
          let state = EpisodeSelectionState(episodes: episodes, currentKey: episodes[9876].sequenceKey)
          assert(state.currentIndex == 9876)
          assert(state.selection(at: 9876) == nil, "current episode must not replay")
          assert(state.selection(at: -1) == nil && state.selection(at: 10000) == nil)
          assert(state.selection(at: 9999) == episodes[9999], "original sequence index must remain intact")
          assert(state.episodes.count == 10000)
          let missing = EpisodeSelectionState(episodes: episodes, currentKey: "missing")
          assert(missing.currentIndex == nil && missing.selection(at: 0) == episodes[0])
          let empty = EpisodeSelectionState(episodes: [], currentKey: "missing")
          assert(empty.currentIndex == nil && empty.selection(at: 0) == nil)
          let duplicates = EpisodeSelectionState(episodes: [episodes[0], episodes[0], episodes[1]], currentKey: episodes[0].sequenceKey)
          assert(duplicates.selection(at: 1) == nil, "duplicate current identity must not replay")
          assert(duplicates.selection(at: 2) == episodes[1])
          print("PASS: production episode state preserves 10000-item sequence, current identity and safe selection")
      }
  }
SWIFT
Dir.mktmpdir('atv-episode-selection-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: episode selection state' unless status.success?
end
