require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
path = "#{root}/BilibiliLive/Component/Video/DetailRelatedVideos.swift"
abort 'FAIL: production detail related state missing' unless File.exist?(path)
state = File.read(path)[/@MainActor final class DetailRelatedState:.*?(?=struct DetailRelatedVideos:)/m]
abort 'FAIL: production detail state missing' unless state
play = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")[/struct PlayInfo:.*?(?=enum VideoPlayerMode)/m]
swift = <<~SWIFT
  import Foundation
  import Combine
  struct PlayContextKey { let aid: Int; let cid: Int; let epid: Int; let seasonId: Int }
  #{play}
  #{state}
  @main struct Check {
      @MainActor static func main() {
          let state = DetailRelatedState()
          let entries = (0..<10000).map { PlayInfo(aid: $0 + 1, cid: $0 + 2, title: "item \($0)") }
          state.update(entries, currentAid: 9877)
          assert(state.currentIndex == 9876 && state.entries.count == 10000)
          assert(state.episodeRanges.count == 500 && state.episodeRanges.last == 9980..<10000)
          assert(state.selection(at: 9999) == entries[9999])
          assert(state.selection(at: -1) == nil && state.selection(at: 10000) == nil)
          let version = state.version
          state.update([], currentAid: 9877)
          assert(state.entries.isEmpty && state.currentIndex == nil && state.version > version)
          assert(state.selection(at: 0) == nil, "old collection must not remain after detail refresh")
          state.update([entries[0], entries[0]], currentAid: 1)
          assert(state.entries.count == 2 && state.selection(at: 1) == entries[0])
          let episodes = (0..<41).map { PlayInfo(aid: 1, cid: $0 + 1, title: "episode \($0)") }
          state.update(episodes, currentAid: 1, currentKey: episodes[37].sequenceKey)
          assert(state.currentIndex == 37)
          assert(state.episodeRanges == [0..<20, 20..<40, 40..<41])
          let request = state.scrollRequest
          state.scroll(to: 40)
          assert(state.scrollIndex == 40 && state.scrollRequest == request + 1)
          state.scroll(to: 41)
          assert(state.scrollRequest == request + 1)
          state.update(Array(episodes.prefix(19)), currentAid: 1)
          assert(state.episodeRanges.isEmpty)
          print("PASS: production detail rows preserve order and safely replace stale collection state")
      }
  }
SWIFT
Dir.mktmpdir('atv-detail-state-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: detail state' unless status.success?
end
