require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/ReplyDetailViewController.swift")
state = source[/@MainActor final class ReplyDetailState:.*?(?=struct ReplyDetailScreen:)/m]
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
models = request[/struct Replys:.*?(?=struct BangumiSeasonInfo:)/m]
abort 'FAIL: production reply state/model missing' unless state && models
swift = <<~SWIFT
  import Foundation
  import Combine
  #{models}
  @MainActor enum WebRequest {
      static var pages: [Int] = []
      static var callbacks: [(Result<Replys, Error>) -> Void] = []
      static func requestChildReplies(aid: Int, root: Int, page: Int, callback: @escaping (Result<Replys, Error>) -> Void) {
          pages.append(page)
          callbacks.append(callback)
      }
  }
  #{state}
  @main struct Check {
      @MainActor static func main() {
          func reply(_ id: Int, parent: Int? = nil, text: String = "text") -> Replys.Reply {
              .init(member: .init(uname: "owner", avatar: ""), content: .init(message: text, pictures: nil, emote: nil, jump_url: nil), replies: nil, rpid: id, parent: parent, like: 1, rcount: 0, ctime: 1)
          }
          let state = ReplyDetailState(reply: reply(1), aid: 2)
          state.loadMore()
          state.loadMore()
          assert(WebRequest.pages == [1] && state.loading)
          WebRequest.callbacks.removeFirst()(.success(.init(replies: (2...21).map { reply($0, parent: 1) }, hots: nil, top_replies: nil)))
          assert(state.replies.count == 20 && state.hasMore && !state.loading)
          assert(state.target(for: state.replies[0]) == "owner")
          assert(state.target(for: reply(22, parent: 1, text: "回复 @owner")) == nil)
          state.loadMore()
          WebRequest.callbacks.removeFirst()(.failure(NSError(domain: "fixture", code: 1)))
          assert(state.failed && !state.loading)
          state.loadMore()
          assert(WebRequest.pages == [1, 2, 2])
          state.stop()
          WebRequest.callbacks.removeFirst()(.success(.init(replies: [], hots: nil, top_replies: nil)))
          assert(state.replies.count == 20 && state.hasMore)
          state.loadMore()
          WebRequest.callbacks.removeFirst()(.success(.init(replies: [], hots: nil, top_replies: nil)))
          assert(!state.hasMore && !state.loading)
          print("PASS: actual reply state serializes pagination, retries errors, resolves targets and rejects dismissed responses")
      }
  }
SWIFT
Dir.mktmpdir('atv-reply-state-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: reply state' unless status.success?
end
