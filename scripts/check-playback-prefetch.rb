require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/PlayContextCache.swift")
feed = File.read("#{root}/BilibiliLive/Component/Feed/StandardVideoCollectionViewController.swift")
detail = File.read("#{root}/BilibiliLive/Component/Video/VideoDetailViewController.swift")
warmup = File.read("#{root}/BilibiliLive/Component/Video/PlayerMediaWarmup.swift")
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
view_model = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewModel.swift")
abort 'FAIL: regular playback must hand prepared media to its playback plugin' unless view_model.include?('mediaWarmupManager: mediaWarmupManager)') && !view_model.include?('mediaWarmupManager: playMode == .feedFlow')
abort 'FAIL: warmup must include the default audio index only' unless loader.include?('if isFirst { primaryAudioInfo = info }') && loader.include?('async let audioIndex') && warmup.include?('prewarmPrimaryMediaIndexes()')
abort 'FAIL: warmup completion must reject invalidated generations before cache reuse' unless warmup.match?(/entry\.task\.value\s+guard cancellationGeneration == generation/m)
abort 'FAIL: focus prefetch must be delayed and exclude non-video identities' unless feed.include?('milliseconds(750)') && feed.include?('record.aid > 0') && feed.include?('identity != self.prefetchIdentity')
abort 'FAIL: detail must pass shared preparation into playback' unless detail.include?('playContextCache: isBangumi ? nil : prefetchCache') && detail.include?('mediaWarmupManager: isBangumi ? nil : prefetchMedia')
abort 'FAIL: refresh must detach the old preparation scope' unless feed.match?(/func reloadData\(\).*?clearPrefetch\(\)/m) && feed.include?('prefetchCache = PlayContextCache()')
abort 'FAIL: focus changes must preserve the bounded cache' if feed[/collectionVC.onFocusedData.*?(?=NotificationCenter.default.addObserver)/m].include?('self.clearPrefetch()')
abort 'FAIL: foreground cache misses must skip segment preloading' unless warmup.include?('warmSegments: Bool = false') && warmup.include?('startSeconds: nil') && warmup.include?('preparedMedia(for: playInfo, warmSegments: true)') && warmup.match?(/let media = try await resolve.*if warmSegments.*await media.delegate.prewarmSegments/m)
quality = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoQualityPlugin.swift")
abort 'FAIL: AV1 menu visibility must preserve original stream indices' unless quality.include?('videoStreams.enumerated().map { index, stream in') && quality.include?('action.attributes.insert(.hidden)') && quality.include?('action.attributes.remove(.hidden)')
request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
abort 'FAIL: followed folders must publish before title repair and update incrementally' unless request.match?(/onListReady\?\(result\).*let unresolved.*for await.*onTitle\?\(id, title\)/m)
abort 'FAIL: cache expiry or pressure cleanup missing' unless source.include?('addingTimeInterval(60)') && warmup.include?('timeIntervalSince(date) >= 60') && feed.include?('didReceiveMemoryWarningNotification') && detail.include?('didReceiveMemoryWarningNotification')
abort 'FAIL: media warmup must remain bounded' unless warmup.include?('maxPreparedEntries = 4') && source.include?('maxEntries = 12')

fixture = <<~'SWIFT'
  import Foundation
  struct VideoDetail: Sendable { let aid: Int }
  struct PlayerInfo: Sendable { let cid: Int }
  struct VideoPlayURLInfo: Sendable { let aid: Int }
  struct PlayURLRequestOptions: Sendable {
      static let featuredPreview = Self()
      static let regular = Self()
  }
  struct PlayInfo: Sendable {
      let aid: Int
      let cid: Int?
      var epid: Int? { nil }
      var seasonId: Int? { nil }
      var isBangumi: Bool { false }
      var contextKey: PlayContextKey { .init(aid: aid, cid: cid ?? 0, epid: 0, seasonId: 0) }
  }
  enum PlayInfoResolver {
      static func resolve(_ info: PlayInfo) async throws -> PlayInfo { info }
  }
  enum AccountManager {
      struct Token: Sendable { let mid: Int }
      static var currentToken: Token? { nil }
  }
  enum Settings {
      struct Quality { let qn: Int }
      static var mediaQuality: Quality { Quality(qn: 80) }
      static var audioPreferences: [String] { [] }
      static var videoCodecPreference: Bool { false }
      static var disableAV1: Bool { false }
  }
  actor Requests {
      static let shared = Requests()
      var details = 0
      var infos = 0
      var urls = 0
      func detail() { details += 1 }
      func info() { infos += 1 }
      func url() { urls += 1 }
      func counts() -> [Int] { [details, infos, urls] }
  }
  enum WebRequest {
      static func requestDetailVideo(aid: Int) async throws -> VideoDetail {
          await Requests.shared.detail()
          // Simulate a transport completing even after cancellation.
          try? await Task.sleep(for: .milliseconds(40))
          return VideoDetail(aid: aid)
      }
      static func requestPlayerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
          await Requests.shared.info()
          try await Task.sleep(for: .milliseconds(30))
          return PlayerInfo(cid: cid)
      }
      static func requestPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions) async throws -> VideoPlayURLInfo {
          await Requests.shared.url()
          try await Task.sleep(for: .milliseconds(30))
          return VideoPlayURLInfo(aid: aid)
      }
      static func requestPcgPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions) async throws -> VideoPlayURLInfo {
          try await requestPlayUrl(aid: aid, cid: cid, options: options)
      }
  }
SWIFT

tests = <<~'SWIFT'
  @main struct Checks {
      static func main() async throws {
          let cache = PlayContextCache()
          let info = PlayInfo(aid: 1, cid: 10)
          async let context = cache.context(for: info, mode: .regular)
          async let detail = cache.detail(aid: 1)
          async let player = cache.playerInfo(aid: 1, cid: 10)
          _ = try await (context, detail, player)
          let first = await Requests.shared.counts()
          assert(first == [1, 1, 1], "detail entry and playback must share in-flight requests")
          _ = try await cache.context(for: info, mode: .regular)
          let second = await Requests.shared.counts()
          assert(second == first, "warm context must not request again")
          await cache.cancelAll()
          _ = try await cache.context(for: info, mode: .regular)
          let refreshed = await Requests.shared.counts()
          assert(refreshed == [2, 2, 2], "refresh must clear all cached metadata")

          let late = Task { try await cache.detail(aid: 2) }
          try await Task.sleep(for: .milliseconds(5))
          await cache.cancelAll()
          do {
              _ = try await late.value
              fatalError("late result survived cache generation change")
          } catch is CancellationError { }
          let before = await Requests.shared.counts()
          _ = try await cache.detail(aid: 2)
          let after = await Requests.shared.counts()
          assert(after[0] == before[0] + 1, "late result must not repopulate cache")

          for aid in 10..<24 { _ = try await cache.context(for: PlayInfo(aid: aid, cid: aid), mode: .regular) }
          let capacityBefore = await Requests.shared.counts()
          _ = try await cache.context(for: PlayInfo(aid: 10, cid: 10), mode: .regular)
          let capacityAfter = await Requests.shared.counts()
          assert(capacityAfter[2] == capacityBefore[2] + 1, "old playback contexts must be evicted")
          print("PASS: actual Swift6 cache dedup, refresh invalidation, late completion rejection, recovery and bounded context eviction")
      }
  }
SWIFT

Dir.mktmpdir('atv-playback-prefetch-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: fixture + source + tests)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: playback prefetch runtime checks' unless status.success?
end
puts 'PASS: focus dwell, shared handoff, TTL, pressure cleanup and capacity source contracts'
warmup_fixture = <<~'SWIFT'
  import Foundation
  struct PlayInfo: Sendable {
      let aid: Int
      var cid: Int? { aid }
      var sequenceKey: String { String(aid) }
      var lastPlayCid: Int? { nil }
      var playTimeInSecond: Int? { nil }
  }
  enum PlayInfoResolver {
      static func resolve(_ info: PlayInfo) async throws -> PlayInfo { info }
  }
  enum AccountManager {
      struct Token: Sendable { let mid: Int }
      static var currentToken: Token? { nil }
  }
  enum Settings {
      struct Quality { let qn: Int }
      static var mediaQuality: Quality { Quality(qn: 80) }
      static var audioPreferences: [String] { [] }
      static var videoCodecPreference: Bool { false }
      static var disableAV1: Bool { false }
  }
  enum PlayContextMode { case regular }
  struct WarmupPlayerInfo: Sendable { let last_play_cid: Int; let playTimeInSecond: Int }
  struct Snapshot: Sendable { let videoPlayURLInfo: Int; let playerInfo: WarmupPlayerInfo? }
  actor PlayContextCache {
      func context(for info: PlayInfo, mode: PlayContextMode) -> Snapshot {
          Snapshot(videoPlayURLInfo: info.aid, playerInfo: nil)
      }
  }
  actor SegmentProbe {
      static let shared = SegmentProbe()
      var pending: CheckedContinuation<Void, Never>?
      func warm() async { await withCheckedContinuation { pending = $0 } }
      func started() -> Bool { pending != nil }
      func finish() { pending?.resume(); pending = nil }
  }
  struct WarmDelegate: Sendable {
      func prewarmSegments(at seconds: Int) async { await SegmentProbe.shared.warm() }
  }
  final class PreparedPlayerMedia: Sendable { let delegate = WarmDelegate() }
  actor PreparationProbe {
      static let shared = PreparationProbe()
      var pending = [CheckedContinuation<PreparedPlayerMedia, Never>]()
      func prepare() async -> PreparedPlayerMedia {
          await withCheckedContinuation { pending.append($0) }
      }
      func count() -> Int { pending.count }
      func finish(_ index: Int) { pending[index].resume(returning: PreparedPlayerMedia()) }
  }
  enum PlayerMediaFactory {
      static func prepare(aid: Int, urlInfo: Int, playerInfo: WarmupPlayerInfo?, startSeconds: Int?) async throws -> PreparedPlayerMedia {
          await PreparationProbe.shared.prepare()
      }
  }
SWIFT
warmup_tests = <<~'SWIFT'
  extension PlayerMediaWarmupManager {
      func pendingCount() -> Int { inFlight.count }
      func preparedCount() -> Int { prepared.count }
  }
  @main struct WarmupCheck {
      static func waitFor(_ count: Int) async throws {
          for _ in 0..<200 {
              if await PreparationProbe.shared.count() == count { return }
              try await Task.sleep(for: .milliseconds(5))
          }
          fatalError("Preparation did not start")
      }
      static func main() async throws {
          let manager = PlayerMediaWarmupManager(playContextCache: PlayContextCache())
          let info = PlayInfo(aid: 1)
          let old = Task { try await manager.preparedMedia(for: info) }
          try await waitFor(1)
          await manager.cancelAll()
          let fresh = Task { try await manager.preparedMedia(for: info) }
          try await waitFor(2)
          await PreparationProbe.shared.finish(1)
          let newMedia = try await fresh.value
          await PreparationProbe.shared.finish(0)
          do {
              _ = try await old.value
              fatalError("Invalidated warmup returned a new generation's media")
          } catch is CancellationError { }
          let reused = try await manager.preparedMedia(for: info)
          assert(reused === newMedia)
          let count = await PreparationProbe.shared.count()
          assert(count == 2)
          let cancelled = Task { try await manager.preparedMedia(for: PlayInfo(aid: 2)) }
          try await waitFor(3)
          cancelled.cancel()
          await PreparationProbe.shared.finish(2)
          do {
              _ = try await cancelled.value
              fatalError("Cancelled waiter succeeded")
          } catch is CancellationError { }
          let pending = await manager.pendingCount()
          assert(pending == 0, "Completed preparation must leave the bounded in-flight set")
          _ = try await manager.preparedMedia(for: PlayInfo(aid: 2))
          let finalCount = await PreparationProbe.shared.count()
          assert(finalCount == 3, "Cancelling a waiter must not discard shared preparation")
          let background = Task { try await manager.preparedMedia(for: PlayInfo(aid: 3), warmSegments: true) }
          try await waitFor(4)
          await PreparationProbe.shared.finish(3)
          for _ in 0..<200 {
              if await SegmentProbe.shared.started() { break }
              try await Task.sleep(for: .milliseconds(5))
          }
          let warmingStarted = await SegmentProbe.shared.started()
          assert(warmingStarted, "Background warming must start")
          let foreground = try await manager.preparedMedia(for: PlayInfo(aid: 3))
          await SegmentProbe.shared.finish()
          let warmed = try await background.value
          assert(foreground === warmed, "Foreground must reuse media before background segment warming completes")
          for aid in 10..<16 {
              let before = await PreparationProbe.shared.count()
              let task = Task { try await manager.preparedMedia(for: PlayInfo(aid: aid)) }
              try await waitFor(before + 1)
              await PreparationProbe.shared.finish(before)
              _ = try await task.value
              let retained = await manager.preparedCount()
              assert(retained <= 4, "Prepared media capacity exceeded")
          }
          await manager.cancelAll()
          let retained = await manager.preparedCount()
          let inProgress = await manager.pendingCount()
          assert(retained == 0 && inProgress == 0, "Scope cleanup must release every entry")
          print("PASS: actual warmup manager rejects stale completion and reuses current media")
      }
  }
SWIFT
manager_source = warmup[warmup.index('actor PlayerMediaWarmupManager')..]
Dir.mktmpdir('atv-warmup-race-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: warmup_fixture + manager_source + warmup_tests)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: warmup runtime checks' unless status.success?
end
puts 'NOTE: does not verify real-network latency, AVPlayer buffering or first-frame timing'
