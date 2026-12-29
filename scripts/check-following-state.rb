require 'open3'
require 'tmpdir'
source = File.read(File.expand_path('../BilibiliLive/Module/Personal/FollowUpsViewController.swift', __dir__))
state = source[/@MainActor final class FollowingUsersState:.*?(?=struct FollowingUsersScreen:)/m]
model = source[/    struct FollowingUser: Codable \{.*?\n    \}/m]
abort 'FAIL: production following state missing' unless state && model
abort 'FAIL: following UP refresh must run on appearance and foreground' unless
  source.match?(/override func viewDidAppear\(_ animated: Bool\) \{.*?state\.reloadIfNeeded\(\)/m) &&
  source.include?('name: UIApplication.didBecomeActiveNotification') &&
  source.match?(/func didBecomeActive\(\) \{\s*guard viewIfLoaded\?\.window != nil.*?state\.reloadIfNeeded\(\)/m)
policy = File.read(File.expand_path('../BilibiliLive/Component/Feed/FeedRefreshPolicy.swift', __dir__))
swift = <<~SWIFT
  import Foundation
  import Combine
  #{policy}
  @MainActor enum WebRequest {
      #{model}
      static var pages: [Int] = []
      static var fail = false
      static func requestFollowing(page: Int) async throws -> [FollowingUser] {
          pages.append(page)
          try await Task.sleep(for: .milliseconds(20))
          if fail { throw NSError(domain: "fixture", code: 1) }
          return (page == 1 ? 0..<40 : 35..<45).map { FollowingUser(mid: $0, uname: "owner", face: URL(string: "https://example.com/avatar")!, sign: "sign") }
      }
  }
  #{state}
  @main struct Check {
      @MainActor static func main() async {
          let state = FollowingUsersState()
          state.loadMore(); state.loadMore()
          while state.loading { await Task.yield() }
          assert(WebRequest.pages == [1] && state.users.count == 40)
          WebRequest.fail = true
          state.loadMore()
          while state.loading { await Task.yield() }
          assert(state.failed && state.users.count == 40)
          WebRequest.fail = false
          state.loadMore()
          while state.loading { await Task.yield() }
          assert(WebRequest.pages == [1, 2, 2] && state.users.count == 45)
          state.loadMore()
          assert(WebRequest.pages == [1, 2, 2], "short page must stop")
          state.reloadIfNeeded()
          assert(!state.loading, "fresh following list must not reload")
          WebRequest.fail = true
          state.reloadIfNeeded(now: Date() + FeedRefreshPolicy.defaultInterval + 1)
          while state.loading { await Task.yield() }
          assert(state.failed && state.users.count == 45 && WebRequest.pages.last == 1)
          WebRequest.fail = false
          state.retry()
          while state.loading { await Task.yield() }
          assert(WebRequest.pages.suffix(2) == [1, 1] && state.users.count == 40,
                 "expired list retries page one and only replaces the data on success")
          let cancelled = FollowingUsersState()
          cancelled.loadMore()
          await Task.yield()
          cancelled.stop()
          try? await Task.sleep(for: .milliseconds(40))
          assert(cancelled.users.isEmpty && !cancelled.loading && !cancelled.failed)
          print("PASS: following pagination coalesces requests, retries same page, deduplicates and cancels without stale state")
      }
  }
SWIFT
Dir.mktmpdir('atv-following-state-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: following state' unless status.success?
end
