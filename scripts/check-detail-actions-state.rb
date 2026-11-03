require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/DetailActionsView.swift")
state = source[/@MainActor final class DetailActionsState:.*?(?=struct DetailActionsView:)/m]
abort 'FAIL: production detail action state missing' unless state
controller = File.read("#{root}/BilibiliLive/Component/Video/VideoDetailViewController.swift")
callback = controller[/        WebRequest.requestLikeStatus\(aid: aid\) \{.*?\n        }/m]
abort 'FAIL: production like status callback missing' unless callback
abort 'FAIL: selected action appearance must not depend on focus' unless source.include?('Image(systemName: isOn ? icon + ".fill" : icon)') && source.include?('Capsule().fill(isOn ? Color(')
swift = <<~SWIFT
  import Foundation
  import Combine
  #{state}
  @MainActor enum WebRequest {
      static var reply: ((Bool) -> Void)?
      static func requestLikeStatus(aid: Int, complete: @escaping (Bool) -> Void) { reply = complete }
  }
  @MainActor final class Harness {
      let actionsState = DetailActionsState()
      var aid = 1
      var fetchGeneration = 1
      func loadStatus() {
          let generation = fetchGeneration
          let statusAid = aid
  #{callback}
      }
  }
  @main struct Check {
      @MainActor static func main() {
          for success in [true, false] {
              let controller = Harness()
              let state = controller.actionsState
              state.reset(likes: 10, coins: 0, favorites: 0, showsFavorite: true, playTitle: "play")
              controller.loadStatus()
              let change = state.beginLike()!
              WebRequest.reply?(false)
              assert(state.liked, "pending like rejects old GET")
              state.finishLike(change, success: success)
              WebRequest.reply?(false)
              assert(state.liked == success && state.likeCount == (success ? 11 : 10),
                     "late GET cannot undo success; failure still restores state")
              if success {
                  let unlike = state.beginLike()!
                  state.finishLike(unlike, success: true)
                  WebRequest.reply?(true)
                  assert(!state.liked && state.likeCount == 10, "late GET cannot undo unlike")
              }
          }
          let state = DetailActionsState()
          state.reset(likes: 10, coins: 20, favorites: 30, showsFavorite: true, playTitle: "播放")
          assert(state.contentWidth == 834)
          for action in ["coin", "favorite", "follow"] {
              let failedRevision = state.begin(action)!
              assert(state.begin(action) == nil, "coalesce pending mutations")
              assert(!state.acceptsRemote(action))
              assert(state.finish(action, revision: failedRevision, success: false))
              assert(state.acceptsRemote(action), "failure releases pending state for retry")
              let retry = state.begin(action)!
              assert(state.finish(action, revision: retry, success: true))
              assert(!state.acceptsRemote(action), "late status cannot undo committed action")
          }
          assert(state.sentCoins == 0 && state.coinCount == 20 && !state.favorited && state.favoriteCount == 30,
                 "pending or failed requests do not write success counts")
          let oldRevision = state.begin("coin")!
          state.reset(likes: 10, coins: 20, favorites: 30, showsFavorite: true, playTitle: "播放")
          let newRevision = state.begin("coin")!
          assert(!state.finish("coin", revision: oldRevision, success: true))
          assert(state.begin("coin") == nil, "old completion cannot release new request")
          assert(state.finish("coin", revision: newRevision, success: false))
          let failed = state.beginLike()!
          assert(state.liked && state.likeCount == 11 && state.likeInFlight)
          assert(state.beginLike() == nil, "coalesce repeated clicks")
          state.finishLike(failed, success: false)
          assert(!state.liked && state.likeCount == 10 && !state.likeInFlight)
          let success = state.beginLike()!
          state.finishLike(success, success: true)
          assert(state.liked && state.likeCount == 11)
          let stale = state.beginLike()!
          state.reset(likes: 50, coins: 60, favorites: 70, showsFavorite: false, playTitle: "继续播放")
          state.finishLike(stale, success: false)
          assert(!state.liked && state.likeCount == 50 && !state.likeInFlight)
          assert(state.contentWidth == 718 && state.playTitle == "继续播放")
          state.recordCoins(2)
          assert(state.sentCoins == 2 && state.coinCount == 62 && state.likeCount == 51 && state.liked)
          state.recordCoins(1)
          state.recordCoins(0)
          state.recordCoins(-1)
          assert(state.sentCoins == 2 && state.coinCount == 62)
          state.reset(likes: 0, coins: 0, favorites: 0, showsFavorite: true, playTitle: "播放")
          state.liked = true
          let unlike = state.beginLike()!
          assert(state.likeCount == 0)
          state.finishLike(unlike, success: false)
          assert(state.liked && state.likeCount == 0)
          state.recordCoins(1)
          assert(state.likeCount == 0, "coin does not like twice")
          state.reset(likes: 10, coins: 20, favorites: 30, showsFavorite: true, playTitle: "播放")
          let overlapping = state.beginLike()!
          state.recordCoins(1)
          state.finishLike(overlapping, success: false)
          assert(state.liked && state.likeCount == 11 && state.coinCount == 21,
                 "failed like must not undo the independent coin-and-like action")
          print("PASS: detail actions rollback counts, coalesce likes, reject stale completion and bound coins")
      }
  }
SWIFT
Dir.mktmpdir('atv-detail-actions-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: detail action state' unless status.success?
end
