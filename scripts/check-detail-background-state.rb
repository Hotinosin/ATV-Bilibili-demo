require 'open3'
require 'tmpdir'

source = File.read(File.expand_path('../BilibiliLive/Component/Video/DetailCoverView.swift', __dir__))
state = source[/@MainActor final class DetailBackgroundState:.*?(?=struct DetailBackgroundView:)/m]
abort 'FAIL: production background state missing' unless state
swift = <<~SWIFT
  import Foundation
  import Combine
  typealias UIImage = NSObject
  #{state}
  @main struct Check {
      @MainActor static func main() {
          let state = DetailBackgroundState()
          let first = URL(string: "https://example.invalid/first.jpg")!
          let second = URL(string: "https://example.invalid/second.jpg")!
          let original = UIImage()
          assert(state.url == nil && state.image == nil && state.isLoading)
          state.setCover(first)
          state.received(original, for: first)
          assert(state.image === original, "handoff must retain the original image reference")
          state.setCover(first)
          state.setCover(nil)
          assert(state.image === original && state.url == first)
          state.setCover(second)
          assert(state.image == nil, "new cover must release previous handoff")
          state.received(original, for: first)
          assert(state.image == nil, "stale image callback must not overwrite current cover")
          let next = UIImage()
          state.received(next, for: second)
          state.isLoading = false
          assert(state.image === next && !state.isLoading)
          print("PASS: production background preserves image identity, releases replaced cover and ignores stale URL callbacks")
      }
  }
SWIFT
Dir.mktmpdir('atv-detail-background-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: detail background state' unless status.success?
end
