require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/PlayContextCache.swift")
# Reuse the existing complete-cache boundary doubles; control transport completion below.
fixture = File.read("#{root}/scripts/check-playback-prefetch.rb")[/fixture = <<~'SWIFT'\n(.*?)\nSWIFT/m, 1] or abort 'cache fixture missing'
fixture = fixture.sub('static var currentToken: Token? { nil }', <<~'SWIFT')
  private static let state = NSLock()
  nonisolated(unsafe) private static var mid = 1
  static var currentToken: Token? { state.withLock { Token(mid: mid) } }
  static func switchAccount() { state.withLock { mid += 1 } }
SWIFT
fixture = fixture.sub(/  enum WebRequest \{.*\z/m, <<~'SWIFT')
  actor Gate {
      static let shared = Gate()
      var pending = [String: CheckedContinuation<Void, Never>]()
      var counts = [String: Int]()
      func wait(_ key: String) async {
          counts[key, default: 0] += 1
          await withCheckedContinuation { pending[key] = $0 }
      }
      func ready(_ key: String) -> Bool { pending[key] != nil }
      func count(_ key: String) -> Int { counts[key, default: 0] }
      func finish(_ key: String) { pending.removeValue(forKey: key)!.resume() }
  }
  enum WebRequest {
      static func requestDetailVideo(aid: Int) async throws -> VideoDetail {
          await Gate.shared.wait("d"); return VideoDetail(aid: aid)
      }
      static func requestPlayerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
          await Gate.shared.wait("p"); return PlayerInfo(cid: cid)
      }
      static func requestPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions) async throws -> VideoPlayURLInfo {
          VideoPlayURLInfo(aid: aid)
      }
      static func requestPcgPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions) async throws -> VideoPlayURLInfo {
          VideoPlayURLInfo(aid: aid)
      }
  }
SWIFT
tests = <<~'SWIFT'
  @main struct Check {
      static func request(_ cache: PlayContextCache, _ key: String) async throws {
          if key == "d" { _ = try await cache.detail(aid: 1) }
          else { _ = try await cache.playerInfo(aid: 1, cid: 10) }
      }
      static func ready(_ key: String) async {
          for _ in 0..<10000 {
              if await Gate.shared.ready(key) { return }
              await Task.yield()
          }
          fatalError("transport did not suspend")
      }
      static func cancelled(_ task: Task<Void, Error>) async {
          do { try await task.value; fatalError("invalidated waiter succeeded") }
          catch is CancellationError { }
          catch { fatalError("unexpected error: \(error)") }
      }
      static func main() async throws {
          for key in ["d", "p"] {
              for cancelOwner in [true, false] {
                  for _ in 0..<100 {
                      let cache = PlayContextCache()
                      let before = await Gate.shared.count(key)
                      let owner = Task { try await request(cache, key) }
                      await ready(key)
                      let waiter = Task { try await request(cache, key) }
                      for _ in 0..<50 { await Task.yield() }
                      let invalid = cancelOwner ? owner : waiter
                      let valid = cancelOwner ? waiter : owner
                      invalid.cancel()
                      await Gate.shared.finish(key)
                      await cancelled(invalid)
                      try await valid.value
                      try await request(cache, key)
                      let after = await Gate.shared.count(key)
                      assert(after == before + 1, "shared success must remain cached")
                  }
              }
              for switchAccount in [false, true] {
                  let cache = PlayContextCache()
                  let old = Task { try await request(cache, key) }
                  await ready(key)
                  if switchAccount { AccountManager.switchAccount() }
                  else { await cache.cancelAll() }
                  await Gate.shared.finish(key)
                  await cancelled(old)
                  let before = await Gate.shared.count(key)
                  let fresh = Task { try await request(cache, key) }
                  await ready(key)
                  await Gate.shared.finish(key)
                  try await fresh.value
                  let after = await Gate.shared.count(key)
                  assert(after == before + 1, "old generation must not populate new account cache")
              }
              print("PASS: \(key) 200 shared-cancellation cases, generation and account isolation")
          }
      }
  }
SWIFT
Dir.mktmpdir('atv-audit-cache-') do |dir|
  out, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                              '-module-cache-path', '/tmp/atv-audit-probe-cache', '-', '-o', "#{dir}/check",
                              stdin_data: fixture + source + tests)
  abort out unless status.success?
  out, status = Open3.capture2e("#{dir}/check")
  puts out
  abort 'FAIL: production shared cache behavior' unless status.success?
end
