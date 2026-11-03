require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/View/CommentListView.swift")
state = source[/@MainActor final class DetailCommentsState:.*?(?=struct CommentListView:)/m]
abort 'FAIL: production detail comments state missing' unless state
models = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/struct Replys:.*?(?=struct BangumiSeasonInfo:)/m]
swift = <<~SWIFT
  import Foundation
  import Combine
  let prominentFocusScale: CGFloat = 1.08
  #{models}
  #{state}
  @main struct Check {
      @MainActor static func main() {
          func reply(_ id: Int?) -> Replys.Reply {
              .init(member: .init(uname: "owner", avatar: ""), content: .init(message: "message", pictures: nil, emote: nil, jump_url: nil), replies: nil, rpid: id, parent: nil, like: 1, rcount: 0, ctime: 1)
          }
          let state = DetailCommentsState()
          for width: CGFloat in [400, 1600, 1920, 3840] {
              let scaled = (width - 2 * commentListHorizontalInset(for: width)) * prominentFocusScale
              assert(scaled <= width - 24, "focused card must remain within its viewport")
          }
          assert(state.viewportHeight == 0)
          state.update(.init(replies: [reply(1), reply(2), reply(2), reply(3)], hots: [reply(4)], top_replies: [reply(1), reply(1)]))
          assert(state.replies.map { $0.rpid } == [1, 2, 3])
          assert(state.viewportHeight == 620)
          state.update(.init(replies: (1...10000).map { reply($0) }, hots: nil, top_replies: nil))
          assert(state.replies.count == 10000 && state.viewportHeight == 620)
          state.update(.init(replies: nil, hots: [reply(4)], top_replies: nil))
          assert(state.replies.map { $0.rpid } == [4] && state.viewportHeight == 620)
          state.update(.init(replies: [reply(nil), reply(nil)], hots: nil, top_replies: nil))
          assert(state.replies.count == 2, "unidentified comments must not be merged")
          state.update(.init(replies: [], hots: nil, top_replies: nil))
          assert(state.replies.isEmpty && state.viewportHeight == 0)
          print("PASS: production detail comments preserve pinned order, deduplicate and bound viewport")
      }
  }
SWIFT
Dir.mktmpdir('atv-detail-comments-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: detail comments state' unless status.success?
end
